import AppKit

/// Vista di testo con paragrafi strutturati. Gli indicatori degli elenchi sono disegnati, non fanno parte del testo.
final class NoteTextView: NSTextView {
    static let fragmentType = NSPasteboard.PasteboardType("app.coordinator.fragment")

    /// Formato dell'ultimo paragrafo quando è vuoto.
    private(set) var tail = Block()
    private(set) var scale: CGFloat = 1
    private(set) var theme = Theme.current
    var onChange: () -> Void = {}
    var onSelection: () -> Void = {}
    var onFocus: () -> Void = {}
    var loadAttachment: (String) -> NSTextAttachment = { Attachments.make($0, data: nil) }
    var storeFile: (Data, String) -> String? = { _, _ in nil }
    var openFile: (String) -> Void = { _ in }
    /// Apre un collegamento. Il secondo valore chiede una finestra nuova.
    var openLink: (Link, Bool) -> Void = { _, _ in }
    var describe: (Link) -> ChipLook = { ChipLook($0, in: nil) }
    /// Chiede quale file collegare, accanto al rettangolo indicato.
    var chooseLink: (NSRect) -> Void = { _ in }
    /// I segni ">>" che hanno aperto la scelta: il collegamento prende il loro posto.
    private var linkAnchor: NSRange?
    /// Chiede di scegliere l'icona della nota, accanto al rettangolo indicato.
    var chooseIcon: (NSRect) -> Void = { _ in }
    var icon: NoteIcon? {
        didSet {
            guard icon != oldValue else { return }
            normalize(NSRange(location: 0, length: 0))
            syncTyping()
            needsDisplay = true
        }
    }
    /// Colore proprio dell'icona. Senza, segue il tema.
    var iconColor: Theme? { didSet { if iconColor != oldValue { needsDisplay = true } } }
    private var overTitle = false { didSet { if overTitle != oldValue { needsDisplay = true } } }

    private struct Snapshot { var document: NoteDocument; var selection: NSRange }
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    /// Maggiore di zero mentre si ripristina uno stato o si completa un'azione già registrata.
    private var quiet = 0
    private var typing: (end: Int, time: Date, deleting: Bool)?
    private var pendingBlock: Block?
    private var hadTail = true
    private var bypassGuard = false
    private var activeCell: Block.Cell?
    private var hovered: Int?
    private var hoveredCode: Int?
    /// Sostituito nei test: un menu aperto ferma il programma finché qualcuno non sceglie.
    lazy var showMenu: (NSMenu, NSPoint) -> Void = { [unowned self] menu, point in menu.popUp(positioning: nil, at: point, in: self) }
    private var wasInCode = false
    private var hoverArea: NSTrackingArea?

    static func make(width: CGFloat = 600) -> NoteTextView {
        let storage = NSTextStorage(), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = NoteTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100), textContainer: container)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 32, height: 4)
        view.drawsBackground = false
        view.isRichText = true
        view.importsGraphics = true
        // La cronologia è gestita qui sotto: quella di NSTextView non conosce tabelle e sezioni.
        view.allowsUndo = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isContinuousSpellCheckingEnabled = true
        view.isAutomaticLinkDetectionEnabled = true
        view.usesFontPanel = false
        view.usesRuler = false
        view.applyTheme()
        view.setAccessibilityLabel("Testo della nota")
        return view
    }

    private var text: NSTextStorage { textStorage! }
    /// Il testo vivo dell'archivio della vista. Passare da `String` ne farebbe ogni volta una copia intera.
    private var ns: NSString { text.mutableString }

    // MARK: Documento

    var document: NoteDocument { RichText.document(text, tail: tail) }

    func load(_ source: NoteDocument) {
        var document = source
        document.separateTables()
        let selection = selectedRange()
        tail = document.visible.last?.paragraph.block ?? Block()
        text.setAttributedString(RichText.attributed(document, scale: scale, attachment: loadAttachment))
        normalize(NSRange(location: 0, length: text.length))
        setSelectedRange(NSRange(location: min(selection.location, text.length), length: 0))
        undoStack = []
        redoStack = []
        typing = nil
        syncTyping()
        needsDisplay = true
    }

    /// Sostituisce il contenuto con una modifica annullabile e porta il cursore all'inizio di un paragrafo.
    func rewrite(_ document: NoteDocument, caretParagraph: Int) {
        restore(document) { self.location(ofParagraph: caretParagraph) }
    }

    private func restore(_ document: NoteDocument, caret: () -> Int) {
        action { apply(document) }
        setSelectedRange(NSRange(location: min(caret(), ns.length), length: 0))
        scrollRangeToVisible(selectedRange())
        window?.makeFirstResponder(self)
    }

    private func apply(_ source: NoteDocument) {
        var document = source
        document.separateTables()
        let new = RichText.attributed(document, scale: scale, attachment: loadAttachment)
        replace(NSRange(location: 0, length: text.length), with: new, tail: document.visible.last?.paragraph.block ?? Block())
    }

    // MARK: Annulla e ripristina

    private var snapshot: Snapshot { Snapshot(document: document, selection: selectedRange()) }

    private func record() {
        guard quiet == 0 else { return }
        let state = snapshot
        undoStack.append(state)
        // Ogni passo è una copia della nota: con quelle lunghe se ne tengono di meno.
        let limit = max(30, min(200, 60_000 / max(1, state.document.paragraphs.count)))
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack = []
        typing = nil
    }

    /// Registra un solo passo di annullamento per tutte le modifiche fatte in `work`.
    private func action(_ work: () -> Void) {
        record()
        quiet += 1
        work()
        quiet -= 1
    }

    /// I caratteri scritti o cancellati di seguito formano un unico passo.
    private func recordEdit(_ range: NSRange, _ replacement: String?) {
        guard quiet == 0 else { return }
        let length = replacement?.utf16.count ?? 0
        let deleting = replacement == "" && range.length == 1
        guard deleting || (range.length == 0 && length == 1 && replacement != "\n") else { record(); return }
        let continues = typing.map { last in
            last.deleting == deleting && Date.now.timeIntervalSince(last.time) < 2
                && last.end == (deleting ? NSMaxRange(range) : range.location)
        } ?? false
        if !continues { record() }
        typing = (deleting ? range.location : range.location + length, .now, deleting)
    }

    private func step(from: inout [Snapshot], to: inout [Snapshot]) {
        guard let state = from.popLast() else { NSSound.beep(); return }
        to.append(snapshot)
        typing = nil
        quiet += 1
        apply(state.document)
        quiet -= 1
        let location = min(state.selection.location, ns.length)
        setSelectedRange(NSRange(location: location, length: min(state.selection.length, ns.length - location)))
        scrollRangeToVisible(selectedRange())
    }

    @objc func undo(_ sender: Any?) {
        unmarkText()
        var from = undoStack, to = redoStack
        step(from: &from, to: &to)
        (undoStack, redoStack) = (from, to)
    }

    @objc func redo(_ sender: Any?) {
        var from = redoStack, to = undoStack
        step(from: &from, to: &to)
        (redoStack, undoStack) = (from, to)
    }

    private func replace(_ range: NSRange, with new: NSAttributedString, tail newTail: Block? = nil) {
        bypassGuard = true
        defer { bypassGuard = false }
        guard shouldChangeText(in: range, replacementString: new.string) else { return }
        text.replaceCharacters(in: range, with: new)
        if let newTail { tail = newTail; pendingBlock = nil }
        normalize(NSRange(location: range.location, length: new.length))
        didChangeText()
    }

    func setScale(_ value: CGFloat) {
        guard value != scale else { return }
        scale = value
        normalize(NSRange(location: 0, length: text.length))
        syncTyping()
        needsDisplay = true
    }

    func setTheme(_ value: Theme) {
        guard value != theme else { return }
        theme = value
        applyTheme()
        normalize(NSRange(location: 0, length: text.length))
        needsDisplay = true
    }

    private func applyTheme() {
        linkTextAttributes = [.foregroundColor: theme.textColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        selectedTextAttributes = [.backgroundColor: theme.textSelection]
        insertionPointColor = theme.nsColor
    }

    // MARK: Paragrafi

    private func isTail(_ location: Int) -> Bool {
        location >= ns.length && (ns.length == 0 || ns.character(at: ns.length - 1) == 10)
    }

    func block(at location: Int) -> Block {
        if isTail(location) { return tail }
        let start = ns.paragraphRange(for: NSRange(location: min(location, ns.length), length: 0)).location
        return text.attribute(.block, at: start, effectiveRange: nil) as? Block ?? Block()
    }

    private func paragraphs(in range: NSRange) -> [NSRange] {
        var out: [NSRange] = [], location = range.location
        // In fondo a una riga senza a capo il cursore appartiene ancora a quella riga.
        if location == ns.length, !isTail(location) { location -= 1 }
        while location < ns.length {
            let p = ns.paragraphRange(for: NSRange(location: location, length: 0))
            out.append(p)
            location = NSMaxRange(p)
            if location >= NSMaxRange(range) { break }
        }
        return out
    }

    var currentBlock: Block { block(at: selectedRange().location) }

    private func folded(at location: Int) -> [Paragraph]? {
        guard location < ns.length else { return nil }
        return (text.attribute(.folded, at: location, effectiveRange: nil) as? Folded)?.paragraphs
    }

    /// Posizione nel documento, che comprende anche i paragrafi nascosti nelle sezioni chiuse.
    private func paragraphIndex(at location: Int) -> Int {
        var index = 0
        for p in paragraphs(in: NSRange(location: 0, length: location)) where NSMaxRange(p) <= location && ns.character(at: NSMaxRange(p) - 1) == 10 {
            index += 1 + (folded(at: p.location)?.count ?? 0)
        }
        return index
    }

    var paragraphIndex: Int { paragraphIndex(at: selectedRange().location) }

    private func location(ofParagraph index: Int) -> Int {
        var n = 0
        for p in paragraphs(in: NSRange(location: 0, length: ns.length)) {
            n += 1 + (folded(at: p.location)?.count ?? 0)
            if index < n { return p.location }
        }
        return ns.length
    }

    private func table(at location: Int) -> NSTextTable? {
        guard location < text.length else { return nil }
        let style = text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        return (style?.textBlocks.first as? NSTextTableBlock)?.table
    }

    /// Riporta gli attributi visivi in linea con quelli strutturali dei paragrafi toccati.
    private func normalize(_ touched: NSRange) {
        guard !hasMarkedText() else { return }
        // Anche i paragrafi vicini: la loro distanza dipende da tabelle e riquadri accanto.
        let start = max(0, touched.location - 1)
        let range = NSRange(location: start, length: min(NSMaxRange(touched) + 1, ns.length) - min(start, ns.length))
        text.beginEditing()
        for p in paragraphs(in: range) {
            var block = text.attribute(.block, at: p.location, effectiveRange: nil) as? Block ?? Block()
            // Chi scrive su una linea divisoria la trasforma in testo.
            if block.kind == .divider, ns.substring(with: p) != "\n" { block.kind = .body }
            var hidden: Any?
            text.enumerateAttribute(.folded, in: p) { value, _, stop in
                if let value { hidden = value; stop.pointee = true }
            }
            let table = block.cell == nil ? nil : table(at: p.location) ?? RichText.newTable(columns: block.cell!.columns)
            text.enumerateAttributes(in: p) { old, r, _ in
                var a = RichText.attributes(block, old[.inline] as? Inline ?? Inline(), link: old[.link], table: table, scale: scale)
                a[.attachment] = old[.attachment]
                a[.file] = old[.file]
                if let chip = old[.chip] as? Link, ns.character(at: r.location) == 0xFFFC {
                    a[.chip] = chip
                    a[.attachment] = ChipCell.attachment(describe(chip), font: a[.font] as? NSFont ?? .systemFont(ofSize: 13), theme: theme)
                }
                a[.folded] = hidden
                text.setAttributes(a, range: r)
            }
            let previous = p.location > 0 ? self.block(at: p.location - 1) : nil
            let next = NSMaxRange(p) < ns.length ? self.block(at: NSMaxRange(p)) : nil
            let afterTable = previous?.cell != nil, beforeTable = next?.cell != nil, code = block.kind == .mono
            if block.cell == nil, afterTable || beforeTable || code || block.quote {
                let style = RichText.paragraphStyle(block, table: nil, scale: scale).mutableCopy() as! NSMutableParagraphStyle
                if afterTable { style.paragraphSpacingBefore = 12 * scale }
                if beforeTable { style.paragraphSpacing = RichText.tableTopSpace }
                // Margine attorno al riquadro del codice.
                if code, !afterTable, let previous, previous.kind != .mono { style.paragraphSpacingBefore = 8 * scale }
                if code, !beforeTable, next?.kind != .mono { style.paragraphSpacing = 9 * scale }
                // La barra della citazione sporge un po' dalle righe.
                if block.quote, !afterTable, previous?.quote == false { style.paragraphSpacingBefore += 3 * scale }
                if block.quote, !beforeTable, next?.quote != true { style.paragraphSpacing += 3 * scale }
                // La prima riga lascia libero l'angolo con il nome del linguaggio.
                if code, previous?.kind != .mono || afterTable { style.tailIndent = -100 * scale }
                text.addAttribute(.paragraphStyle, value: style, range: p)
            }
            if p.location == 0, iconIndent(block) > 0, let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
                text.addAttribute(.paragraphStyle, value: indented(style, by: iconIndent(block)), range: p)
            }
            if block.kind != .mono {
                for tag in NoteDocument.tagRanges(in: ns.substring(with: p)) {
                    text.addAttribute(.foregroundColor, value: theme.textColor, range: NSRange(location: p.location + tag.location, length: tag.length))
                }
            }
        }
        RichText.joinCells(text, range)
        for code in codeRanges(in: range) { colorCode(code) }
        text.endEditing()
    }

    // MARK: Codice

    private func isCode(_ location: Int) -> Bool { let b = block(at: location); return b.kind == .mono && b.cell == nil }

    /// Riquadri di codice toccati dall'intervallo: ciascuno comprende tutte le righe monospaziate vicine.
    private func codeRanges(in range: NSRange) -> [NSRange] { groups(in: range, where: isCode) { _, _ in true } }

    /// Gruppi di paragrafi consecutivi che soddisfano la condizione, estesi anche oltre l'intervallo.
    private func groups(in range: NSRange, where matches: (Int) -> Bool, joined: (Block, Block) -> Bool) -> [NSRange] {
        var out: [NSRange] = []
        for p in paragraphs(in: range) where p.location >= (out.last.map(NSMaxRange) ?? 0) && matches(p.location) {
            var first = p.location, last = NSMaxRange(p)
            let kind = block(at: first)
            while first > 0 {
                let previous = ns.paragraphRange(for: NSRange(location: first - 1, length: 0)).location
                guard matches(previous), joined(block(at: previous), kind) else { break }
                first = previous
            }
            while last < ns.length, matches(last), joined(kind, block(at: last)) { last = NSMaxRange(ns.paragraphRange(for: NSRange(location: last, length: 0))) }
            out.append(NSRange(location: first, length: last - first))
        }
        return out
    }

    private func language(of code: NSRange) -> CodeLanguage? {
        paragraphs(in: code).lazy.compactMap { self.block(at: $0.location).codeLanguage }.first
    }

    /// Commenti e testi possono occupare più righe: si ricolora sempre l'intero riquadro.
    private func colorCode(_ code: NSRange) {
        guard let language = language(of: code) else { return }
        var free: [NSRange] = []
        text.enumerateAttributes(in: code) { a, r, _ in
            guard (a[.inline] as? Inline)?.highlight == nil, a[.link] == nil else { return }
            text.addAttribute(.foregroundColor, value: NSColor.labelColor, range: r)
            free.append(r)
        }
        // Un a capo morbido vale come fine riga anche per le espressioni regolari.
        for (token, r) in CodeColors.tokens(in: ns.substring(with: code), language) {
            let place = NSRange(location: code.location + r.location, length: r.length)
            for part in free {
                let both = NSIntersectionRange(part, place)
                if both.length > 0 { text.addAttribute(.foregroundColor, value: token.color, range: both) }
            }
        }
    }

    /// Linguaggio del riquadro in cui si trova il cursore.
    var currentLanguage: CodeLanguage? {
        guard isCode(selectedRange().location) else { return nil }
        return codeRanges(in: NSRange(location: codeAnchor, length: 0)).first.flatMap { language(of: $0) } ?? currentBlock.codeLanguage
    }

    /// Una riga vuota in fondo alla nota appartiene al riquadro che la precede.
    private var codeAnchor: Int {
        let location = selectedRange().location
        return isTail(location) && location > 0 ? location - 1 : location
    }

    func setLanguage(_ language: CodeLanguage?) { setLanguage(language, at: codeAnchor) }

    private func setLanguage(_ language: CodeLanguage?, at location: Int) {
        action {
            if let code = codeRanges(in: NSRange(location: location, length: 0)).first {
                guard shouldChangeText(in: code, replacementString: nil) else { return }
                for p in paragraphs(in: code) {
                    var b = block(at: p.location)
                    b.language = language?.rawValue
                    text.addAttribute(.block, value: b, range: p)
                }
                if NSMaxRange(code) == ns.length, isTail(ns.length), tail.kind == .mono { tail.language = language?.rawValue }
                normalize(code)
                didChangeText()
            } else if tail.kind == .mono { changeTail { $0.language = language?.rawValue } }
        }
    }

    private func languageMenu(at location: Int) -> NSMenu {
        let menu = NSMenu(), current = codeRanges(in: NSRange(location: location, length: 0)).first.flatMap { language(of: $0) }
        for (i, language) in ([nil] + CodeLanguage.sorted.map(Optional.some)).enumerated() {
            let item = NSMenuItem(title: language?.label ?? "Testo semplice", action: #selector(languageCommand), keyEquivalent: "")
            item.representedObject = language?.rawValue
            item.tag = location
            item.target = self
            item.state = language == current ? .on : .off
            menu.addItem(item)
            if i == 0 { menu.addItem(.separator()) }
        }
        return menu
    }

    @objc private func languageCommand(_ item: NSMenuItem) {
        setLanguage((item.representedObject as? String).flatMap { CodeLanguage(rawValue: $0) }, at: item.tag)
    }

    /// Nel codice niente correttore, virgolette tipografiche o link automatici.
    override func handleTextCheckingResults(_ results: [NSTextCheckingResult], forRange range: NSRange, types: NSTextCheckingTypes, options: [NSSpellChecker.OptionKey: Any], orthography: NSOrthography, wordCount: Int) {
        super.handleTextCheckingResults(results.filter { !isCode($0.range.location) }, forRange: range, types: types, options: options, orthography: orthography, wordCount: wordCount)
    }

    override func setSpellingState(_ value: Int, range: NSRange) {
        super.setSpellingState(value != 0 && isCode(range.location) ? 0 : value, range: range)
    }

    private func indented(_ style: NSParagraphStyle, by indent: CGFloat) -> NSParagraphStyle {
        let out = style.mutableCopy() as! NSMutableParagraphStyle
        out.firstLineHeadIndent += indent
        out.headIndent += indent
        return out
    }

    // MARK: Ciclo di modifica

    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        if replacementString != nil, !bypassGuard, breaksTable(range) {
            NSSound.beep()
            return false
        }
        if replacementString != nil, !bypassGuard, mergesFolded(range) { return false }
        guard super.shouldChangeText(in: range, replacementString: replacementString) else { return false }
        recordEdit(range, replacementString)
        hadTail = isTail(ns.length)
        pendingBlock = block(at: range.location)
        return true
    }

    /// Una cancellazione può restare dentro una cella oppure comprendere tabelle intere.
    private func breaksTable(_ range: NSRange) -> Bool {
        guard range.length > 0 else { return false }
        let touched = paragraphs(in: range)
        let cells = touched.map { block(at: $0.location).cell }
        guard cells.contains(where: { $0 != nil }) else { return false }
        if Set(cells).count == 1, let last = touched.last {
            let next = NSMaxRange(last)
            let closesCell = isTail(next) || block(at: next).cell != cells[0]
            if NSMaxRange(range) < next || !closesCell { return false }
        }
        for id in Set(cells.compactMap { $0?.table }) {
            let whole = tableRange(id)
            if range.location > whole.location || NSMaxRange(range) < NSMaxRange(whole) { return true }
        }
        return false
    }

    /// Unire un titolo chiuso a un'altra riga farebbe sparire il testo nascosto: prima si riapre la sezione.
    private func mergesFolded(_ range: NSRange) -> Bool {
        let touched = paragraphs(in: NSRange(location: range.location, length: range.length + 1))
        guard range.length > 0, let first = touched.first, let last = touched.last, first != last, range.location > first.location else { return false }
        guard let closed = [first, last].first(where: { folded(at: $0.location) != nil }) else { return false }
        toggleSection(at: closed.location)
        return true
    }

    private func tableRange(_ id: UUID) -> NSRange {
        var out: NSRange?
        text.enumerateAttribute(.block, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            if (value as? Block)?.cell?.table == id { out = out.map { NSUnionRange($0, r) } ?? r }
        }
        return out ?? NSRange(location: 0, length: 0)
    }

    override func didChangeText() {
        if let pendingBlock, !hadTail, isTail(ns.length) { tail = pendingBlock }
        // Dopo una tabella deve sempre restare un paragrafo normale.
        if tail.cell != nil { tail = Block() }
        pendingBlock = nil
        let sel = selectedRange()
        let from = max(0, sel.location - 1)
        normalize(NSRange(location: from, length: min(NSMaxRange(sel) + 1, ns.length) - min(from, ns.length)))
        super.didChangeText()
        syncTyping()
        needsDisplay = true
        onChange()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting, textStorage != nil else { return }
        syncTyping()
        if activeCell != currentBlock.cell { activeCell = currentBlock.cell; needsDisplay = true }
        let inCode = isCode(selectedRange().location)
        if inCode || wasInCode { needsDisplay = true }
        wasInCode = inCode
        onSelection()
    }

    private func syncTyping() {
        guard !hasMarkedText() else { return }
        let location = selectedRange().location
        let block = block(at: location)
        var probe: Int?
        if location > 0, location <= ns.length, ns.character(at: location - 1) != 10 { probe = location - 1 }
        else if selectedRange().length > 0, location < ns.length { probe = location }
        let style = probe.flatMap { text.attribute(.inline, at: $0, effectiveRange: nil) as? Inline } ?? Inline()
        typingAttributes = RichText.attributes(block, style, table: table(at: min(location, max(0, ns.length - 1))), scale: scale)
        if block.cell == nil {
            let style = RichText.paragraphStyle(block, table: nil, scale: scale)
            let isFirst = ns.length == 0 || (!isTail(location) && ns.paragraphRange(for: NSRange(location: location, length: 0)).location == 0)
            typingAttributes[.paragraphStyle] = isFirst ? indented(style, by: iconIndent(block)) : style
        }
    }

    var typingInline: Inline { typingAttributes[.inline] as? Inline ?? Inline() }

    override func becomeFirstResponder() -> Bool {
        onFocus()
        return super.becomeFirstResponder()
    }

    // MARK: Formattazione

    func changeBlocks(_ edit: (inout Block) -> Void) { action { applyBlocks(edit) } }

    private func applyBlocks(_ edit: (inout Block) -> Void) {
        openSections(in: selectedRange())
        let sel = selectedRange()
        let list = paragraphs(in: sel)
        if let first = list.first, let last = list.last {
            let all = NSUnionRange(first, last)
            guard shouldChangeText(in: all, replacementString: nil) else { return }
            for p in list {
                var b = block(at: p.location)
                edit(&b)
                text.addAttribute(.block, value: b, range: p)
            }
            normalize(all)
            if isTail(NSMaxRange(sel)), sel.length > 0 { edit(&tail) }
            didChangeText()
        } else {
            action { changeTail { edit(&$0) } }
        }
        onSelection()
    }

    private func changeTail(_ edit: (inout Block) -> Void) {
        edit(&tail)
        syncTyping()
        if let textContainer { layoutManager?.textContainerChangedGeometry(textContainer) }
        needsDisplay = true
        onChange()
    }

    func setKind(_ kind: Block.Kind) {
        let revert = kind.isList && currentBlock.kind == kind
        // Una riga che si aggiunge a un riquadro di codice ne prende il linguaggio.
        let near = kind == .mono ? codeRanges(in: NSRange(location: max(0, selectedRange().location - 1), length: selectedRange().length + 2)).first.flatMap { language(of: $0) } : nil
        changeBlocks { b in
            b.kind = revert ? .body : kind
            b.checked = false
            if !b.kind.isList { b.indent = 0 }
            b.language = kind == .mono ? b.language ?? near?.rawValue : nil
        }
        if kind == .mono { super.setSpellingState(0, range: ns.paragraphRange(for: selectedRange())) }
    }

    func changeInline(_ edit: (inout Inline) -> Void) {
        let sel = selectedRange()
        guard sel.length > 0 else {
            var style = typingInline
            edit(&style)
            typingAttributes = RichText.attributes(currentBlock, style, table: table(at: min(sel.location, max(0, ns.length - 1))), scale: scale)
            onSelection()
            return
        }
        guard shouldChangeText(in: sel, replacementString: nil) else { return }
        text.enumerateAttribute(.inline, in: sel) { value, r, _ in
            var style = value as? Inline ?? Inline()
            edit(&style)
            text.addAttribute(.inline, value: style, range: r)
        }
        normalize(sel)
        didChangeText()
        onSelection()
    }

    // MARK: Copia dello stile

    private static var copiedStyle: (inline: Inline, kind: Block.Kind)?

    func copyStyle() { Self.copiedStyle = (currentInline, currentBlock.kind) }

    func pasteStyle() {
        guard let style = Self.copiedStyle else { NSSound.beep(); return }
        action {
            if currentBlock.kind != style.kind, style.kind != .divider { changeBlocks { $0.kind = style.kind } }
            changeInline { $0 = style.inline }
        }
    }

    func removeStyle() { changeInline { $0 = Inline() } }

    /// Allegato selezionato, oppure subito prima del cursore.
    var currentFile: String? {
        let sel = selectedRange()
        for i in [sel.location, sel.location - 1] where i >= 0 && i < ns.length {
            if let file = text.attribute(.file, at: i, effectiveRange: nil) as? String { return file }
        }
        return nil
    }

    /// Lo stile condiviso all'inizio della selezione.
    var currentInline: Inline {
        let sel = selectedRange()
        guard sel.length > 0, sel.location < ns.length else { return typingInline }
        return text.attribute(.inline, at: sel.location, effectiveRange: nil) as? Inline ?? Inline()
    }

    func setLink(_ link: String?) {
        let sel = selectedRange()
        guard sel.length > 0, shouldChangeText(in: sel, replacementString: nil) else { return }
        if let link { text.addAttribute(.link, value: link, range: sel) } else { text.removeAttribute(.link, range: sel) }
        normalize(sel)
        didChangeText()
    }

    func toggleChecked() {
        let value = !currentBlock.checked
        changeBlocks { if $0.kind == .check { $0.checked = value } }
    }

    private func toggleCheck(at location: Int) {
        guard isEditable else { return }
        if isTail(location) { action { changeTail { $0.checked.toggle() } }; return }
        let p = ns.paragraphRange(for: NSRange(location: location, length: 0))
        guard shouldChangeText(in: p, replacementString: nil) else { return }
        var b = block(at: location)
        b.checked.toggle()
        text.addAttribute(.block, value: b, range: p)
        normalize(p)
        didChangeText()
    }

    // MARK: Tastiera

    /// In una tabella Invio passa alla riga sotto, e la crea se manca. Maiusc+Invio va a capo dentro la cella.
    override func insertNewline(_ sender: Any?) {
        if let cell = currentBlock.cell { moveDown(from: cell) } else { action { newline(sender) } }
    }

    override func insertLineBreak(_ sender: Any?) {
        if currentBlock.cell != nil { action { newline(sender) } } else { super.insertLineBreak(sender) }
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        if currentBlock.cell != nil { action { newline(sender) } } else { super.insertNewlineIgnoringFieldEditor(sender) }
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, event.modifierFlags.contains(.shift), currentBlock.cell != nil, !hasMarkedText(), isEditable { insertLineBreak(nil) }
        else { super.keyDown(with: event) }
    }

    private func newline(_ sender: Any?) {
        openSections(in: selectedRange())
        let sel = selectedRange()
        let old = currentBlock
        let p = isTail(sel.location) ? NSRange(location: sel.location, length: 0) : ns.paragraphRange(for: sel)
        let empty = isTail(sel.location) || ns.substring(with: p) == "\n"
        if sel.length == 0, empty, old.kind.isList || old.quote {
            changeBlocks { b in
                if b.indent > 0 { b.indent -= 1 } else { b.kind = .body; b.quote = false; b.checked = false }
            }
            return
        }
        super.insertNewline(sender)
        if sel.length == 0, sel.location == p.location, !empty, !old.kind.isList { return }
        var new = old
        new.checked = false
        if old.kind.isHeading || old.kind == .divider { new.kind = .body }
        guard new != old else { return }
        let location = selectedRange().location
        if isTail(location) { changeTail { $0 = new } }
        else {
            let r = ns.paragraphRange(for: NSRange(location: location, length: 0))
            text.addAttribute(.block, value: new, range: r)
            normalize(r)
            syncTyping()
            onChange()
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange(), b = currentBlock
        let atStart = isTail(sel.location) || ns.paragraphRange(for: NSRange(location: min(sel.location, ns.length), length: 0)).location == sel.location
        if sel.length == 0, atStart, b.kind.isList || b.kind == .divider || b.quote || b.indent > 0 {
            changeBlocks { $0.kind = .body; $0.quote = false; $0.indent = 0; $0.checked = false }
            return
        }
        super.deleteBackward(sender)
    }

    override func insertTab(_ sender: Any?) {
        if currentBlock.cell != nil { moveCell(1) }
        else if currentBlock.kind.isList { shiftIndent(1) }
        else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if currentBlock.cell != nil { moveCell(-1) } else { shiftIndent(-1) }
    }

    func shiftIndent(_ delta: Int) { changeBlocks { $0.indent = min(8, max(0, $0.indent + delta)) } }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        if (string as? String) == ">" { offerLink(); return }
        guard (string as? String) == " " else { return }
        let caret = selectedRange().location
        let b = currentBlock
        guard b.kind == .body, b.cell == nil, caret <= ns.length, caret > 0 else { return }
        let start = ns.paragraphRange(for: NSRange(location: caret - 1, length: 0)).location
        let kinds: [String: Block.Kind] = ["- ": .dash, "* ": .bullet, "1. ": .number, "[] ": .check, "[ ] ": .check]
        guard let kind = kinds[ns.substring(with: NSRange(location: start, length: caret - start))] else { return }
        super.insertText("", replacementRange: NSRange(location: start, length: caret - start))
        changeBlocks { $0.kind = kind }
    }

    // MARK: Collegamenti

    /// ">>" apre l'elenco dei file, come in Note.
    private func offerLink() {
        let caret = selectedRange().location
        guard caret >= 2, currentBlock.kind != .mono, ns.substring(with: NSRange(location: caret - 2, length: 2)) == ">>" else { return }
        let anchor = NSRange(location: caret - 2, length: 2)
        linkAnchor = anchor
        chooseLink(caretRect())
    }

    /// Rettangolo del cursore, o della selezione, in coordinate della vista.
    func caretRect() -> NSRect {
        guard let window else { return NSRect(origin: textContainerOrigin, size: NSSize(width: 1, height: 16)) }
        var rect = convert(window.convertFromScreen(firstRect(forCharacterRange: selectedRange(), actualRange: nil)), from: nil)
        rect.size.width = max(1, rect.width)
        return rect
    }

    /// Mette un collegamento al posto dei ">>" o della selezione.
    func insertLink(_ link: Link) {
        if let anchor = linkAnchor, NSMaxRange(anchor) <= ns.length, ns.substring(with: anchor) == ">>" { setSelectedRange(anchor) }
        linkAnchor = nil
        var paragraph = Paragraph(block: Block(), runs: [Run(text: link.title, link: link.url)])
        // Con uno spazio dopo si continua subito a scrivere.
        let end = NSMaxRange(selectedRange())
        if end >= ns.length || ns.character(at: end) != 32 { paragraph.runs.append(Run(text: " ")) }
        insert(NoteDocument(paragraphs: [paragraph]))
    }

    func forgetLinkAnchor() { linkAnchor = nil }

    /// I titoli e le icone dei file collegati possono essere cambiati altrove.
    func refreshChips() {
        normalize(NSRange(location: 0, length: ns.length))
        needsDisplay = true
    }

    func chip(at point: NSPoint) -> (link: Link, location: Int)? {
        guard let lm = layoutManager, let container = textContainer, ns.length > 0 else { return nil }
        let p = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: p, in: container), i = lm.characterIndexForGlyph(at: glyph)
        guard i < ns.length, let link = text.attribute(.chip, at: i, effectiveRange: nil) as? Link,
              lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(p) else { return nil }
        return (link, i)
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        guard let url = (link as? URL)?.absoluteString ?? link as? String else { return }
        openLink(Link(url: url, title: ""), NSEvent.modifierFlags.contains(.command))
    }

    private func chipMenu(_ chip: (link: Link, location: Int)) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(BlockMenuItem("Apri") { [weak self] in self?.openLink(chip.link, false) })
        if chip.link.file != nil { menu.addItem(BlockMenuItem("Apri in una nuova finestra") { [weak self] in self?.openLink(chip.link, true) }) }
        if isEditable {
            menu.addItem(.separator())
            menu.addItem(BlockMenuItem("Rimuovi collegamento") { [weak self] in
                guard let self, chip.location < ns.length else { return }
                replaceSelection(NSRange(location: chip.location, length: 1))
            })
        }
        return menu
    }

    private func replaceSelection(_ range: NSRange) { action { replace(range, with: NSAttributedString()) } }

    // MARK: Tabelle

    private func moveCell(_ step: Int) {
        guard let cell = currentBlock.cell else { return }
        let next = cell.row * cell.columns + cell.column + step
        guard next >= 0 else { return }
        if !select(cell.table, next / cell.columns, next % cell.columns), step > 0 { editTable(.addRow(after: cell.row)) }
    }

    private func moveDown(from cell: Block.Cell) {
        if select(cell.table, cell.row + 1, cell.column) { return }
        editTable(.addRow(after: cell.row))
        _ = select(cell.table, cell.row + 1, cell.column)
    }

    private func select(_ table: UUID, _ row: Int, _ column: Int) -> Bool {
        for p in paragraphs(in: tableRange(table)) {
            if let c = block(at: p.location).cell, c.row == row, c.column == column {
                setSelectedRange(NSRange(location: p.location, length: 0))
                scrollRangeToVisible(selectedRange())
                return true
            }
        }
        return false
    }

    /// Posizione del testo per un clic nello spazio vuoto di una cella. `nil` se il punto è sul testo o fuori dalle tabelle.
    private func emptyCellSpot(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let container = textContainer, ns.length > 0 else { return nil }
        let o = textContainerOrigin, target = NSPoint(x: point.x - o.x, y: point.y - o.y)
        let near = lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -o.x, dy: -o.y), in: container), actualGlyphRange: nil)
        // Una cella può essere più bassa della sua riga: l'altezza utile è quella dell'intera riga.
        struct Row: Hashable { var table: UUID; var row: Int }
        var heights: [Row: NSRect] = [:], cells: [(cell: Block.Cell, paragraph: NSRange, rect: NSRect)] = []
        for p in paragraphs(in: near) {
            guard let cell = block(at: p.location).cell,
                  let b = (text.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first else { continue }
            let r = lm.boundsRect(for: b, glyphRange: lm.glyphRange(forCharacterRange: p, actualCharacterRange: nil))
            guard r.width > 0 else { continue }
            cells.append((cell, p, r))
            let row = Row(table: cell.table, row: cell.row)
            heights[row] = heights[row]?.union(r) ?? r
        }
        let hit = cells.filter { item in
            guard let row = heights[Row(table: item.cell.table, row: item.cell.row)] else { return false }
            return target.y >= row.minY && target.y < row.maxY && target.x >= item.rect.minX && target.x < item.rect.maxX
        }
        guard !hit.isEmpty else { return nil }
        // Riga di testo della cella alla stessa altezza del clic, oppure la più vicina.
        var best: (distance: CGFloat, used: NSRect, characters: NSRange)?
        for item in hit {
            lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(forCharacterRange: item.paragraph, actualCharacterRange: nil)) { _, used, _, glyphs, _ in
                let distance = max(0, used.minY - target.y, target.y - used.maxY)
                if best.map({ distance < $0.distance }) ?? true { best = (distance, used, lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) }
            }
        }
        guard let best else { return nil }
        var end = NSMaxRange(best.characters)
        if end > best.characters.location, ns.character(at: end - 1) == 10 { end -= 1 }
        guard end > best.characters.location else { return best.characters.location }
        if best.distance == 0, target.x >= best.used.minX, target.x <= best.used.maxX - container.lineFragmentPadding { return nil }
        if target.x <= best.used.minX { return best.characters.location }
        if target.x >= best.used.maxX - container.lineFragmentPadding { return end }
        var fraction: CGFloat = 0
        let i = lm.characterIndex(for: NSPoint(x: target.x, y: best.used.midY), in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        return min(end, max(best.characters.location, i + (fraction > 0.5 ? 1 : 0)))
    }

    /// Mette il cursore nella cella e segue il trascinamento, come farebbe un clic sul testo.
    private func trackSelection(from anchor: Int) {
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: anchor, length: 0))
        while let event = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), event.type == .leftMouseDragged {
            autoscroll(with: event)
            let point = convert(event.locationInWindow, from: nil)
            let i = min(ns.length, emptyCellSpot(at: point) ?? characterIndexForInsertion(at: point))
            setSelectedRange(NSRange(location: min(anchor, i), length: abs(i - anchor)))
        }
    }

    enum TableEdit { case addRow(after: Int), addColumn(after: Int), moveRow(Int), moveColumn(Int), deleteRow, deleteColumn, deleteTable, toText }

    func insertTable(rows: Int = 3, columns: Int = 2) {
        guard currentBlock.cell == nil else { NSSound.beep(); return }
        action { placeTable(rows, columns) }
    }

    private func placeTable(_ rows: Int, _ columns: Int) {
        openSections(in: selectedRange())
        var doc = document
        let i = min(paragraphIndex, doc.paragraphs.count - 1), id = UUID()
        var cells: [Paragraph] = []
        for r in 0..<rows {
            for c in 0..<columns { cells.append(Paragraph(block: Block(cell: Block.Cell(table: id, row: r, column: c, columns: columns)))) }
        }
        let reuse = doc.paragraphs[i].runs.isEmpty && i > 0
        let at = reuse ? i : i + 1
        if reuse { doc.paragraphs.remove(at: i) }
        doc.paragraphs.insert(contentsOf: cells, at: at)
        let after = at + cells.count
        // Dopo la tabella serve una riga su cui continuare a scrivere.
        if after == doc.paragraphs.count { doc.paragraphs.append(Paragraph(block: Block())) }
        // Se un'altra tabella precede questa, separateTables aggiunge una riga in mezzo.
        let shift = at > 0 && doc.paragraphs[at - 1].block.cell != nil ? 1 : 0
        rewrite(doc, caretParagraph: at + shift)
    }

    func editTable(_ edit: TableEdit) {
        guard let cell = currentBlock.cell else { return }
        var doc = document
        guard let first = doc.paragraphs.firstIndex(where: { $0.block.cell?.table == cell.table }),
              let last = doc.paragraphs.lastIndex(where: { $0.block.cell?.table == cell.table }) else { return }
        var content: [[[Paragraph]]] = []
        for p in doc.paragraphs[first...last] {
            guard let c = p.block.cell else { continue }
            while content.count <= c.row { content.append(Array(repeating: [], count: c.columns)) }
            content[c.row][c.column].append(p)
        }
        var target = (cell.row, cell.column)
        switch edit {
        case .addRow(let r):
            content.insert(Array(repeating: [Paragraph()], count: cell.columns), at: r + 1)
            target = (r + 1, 0)
        case .addColumn(let c):
            for r in content.indices { content[r].insert([Paragraph()], at: c + 1) }
            target.1 = c + 1
        case .moveRow(let step):
            guard content.indices.contains(cell.row + step) else { return }
            content.swapAt(cell.row, cell.row + step)
            target.0 += step
        case .moveColumn(let step):
            guard (0..<cell.columns).contains(cell.column + step) else { return }
            for r in content.indices { content[r].swapAt(cell.column, cell.column + step) }
            target.1 += step
        case .deleteRow: content.remove(at: cell.row)
        case .deleteColumn: for r in content.indices { content[r].remove(at: cell.column) }
        case .deleteTable: content = []
        case .toText: break
        }
        var new: [Paragraph] = [], caret = first
        if case .toText = edit {
            for row in content {
                var line = Paragraph()
                for (i, cellContent) in row.enumerated() {
                    if i > 0 { line.runs.append(Run(text: "\t")) }
                    for p in cellContent { line.runs.append(contentsOf: p.runs) }
                }
                new.append(line)
            }
        } else {
            let columns = content.first?.count ?? 0
            for (r, row) in content.enumerated() {
                for (c, cellContent) in row.enumerated() {
                    if (r, c) == (min(target.0, content.count - 1), min(target.1, columns - 1)) { caret = first + new.count }
                    for var p in cellContent.isEmpty ? [Paragraph()] : cellContent {
                        p.block.cell = .init(table: cell.table, row: r, column: c, columns: columns)
                        new.append(p)
                    }
                }
            }
        }
        doc.paragraphs.replaceSubrange(first...last, with: new)
        rewrite(doc, caretParagraph: caret)
    }

    @objc private func tableCommand(_ item: NSMenuItem) {
        guard let cell = currentBlock.cell else { return }
        switch item.tag {
        case 0: editTable(.addRow(after: cell.row - 1))
        case 1: editTable(.addRow(after: cell.row))
        case 2: editTable(.addColumn(after: cell.column - 1))
        case 3: editTable(.addColumn(after: cell.column))
        case 4: editTable(.deleteRow)
        case 5: editTable(.deleteColumn)
        case 6: editTable(.toText)
        case 8: editTable(.moveRow(-1))
        case 9: editTable(.moveRow(1))
        case 10: editTable(.moveColumn(-1))
        case 11: editTable(.moveColumn(1))
        default: editTable(.deleteTable)
        }
    }

    private static let rowItems = [(0, "Aggiungi riga sopra"), (1, "Aggiungi riga sotto"), (8, "Sposta riga in su"), (9, "Sposta riga in giù"), (4, "Elimina riga")]
    private static let columnItems = [(2, "Aggiungi colonna prima"), (3, "Aggiungi colonna dopo"), (10, "Sposta colonna a sinistra"), (11, "Sposta colonna a destra"), (5, "Elimina colonna")]
    private static let tableItems = [(6, "Converti in testo"), (7, "Elimina tabella")]

    private func tableMenu(_ groups: [[(Int, String)]]) -> NSMenu {
        let menu = NSMenu()
        for (i, group) in groups.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for (tag, title) in group {
                let item = NSMenuItem(title: title, action: #selector(tableCommand), keyEquivalent: "")
                item.tag = tag
                item.target = self
                menu.addItem(item)
            }
        }
        return menu
    }

    /// Maniglie della riga e della colonna in cui si trova il cursore.
    func tableHandles() -> (row: NSRect, column: NSRect)? {
        guard isEditable, let cell = currentBlock.cell else { return nil }
        let cells = cellRects(cell.table)
        guard let table = cells.values.reduce(nil, { $0?.union($1) ?? $1 }), let current = cells[cell] else { return nil }
        return (NSRect(x: table.minX - 17, y: current.midY - 13, width: 12, height: 26),
                NSRect(x: current.midX - 13, y: table.minY - 15, width: 26, height: 12))
    }

    private func cellRects(_ table: UUID) -> [Block.Cell: NSRect] {
        guard let lm = layoutManager else { return [:] }
        var out: [Block.Cell: NSRect] = [:]
        for p in paragraphs(in: tableRange(table)) {
            guard let c = block(at: p.location).cell,
                  let b = (text.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first else { continue }
            var r = lm.boundsRect(for: b, glyphRange: lm.glyphRange(forCharacterRange: p, actualCharacterRange: nil))
            guard r.width > 0 else { continue }
            r = r.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            out[c] = out[c]?.union(r) ?? r
        }
        return out
    }

    /// Griglia delle tabelle. Un solo tracciato, così le linee trasparenti non si scuriscono dove si incrociano.
    private func drawTables(in range: NSRange) {
        var done = Set<UUID>()
        for p in paragraphs(in: range) {
            guard let id = block(at: p.location).cell?.table, done.insert(id).inserted else { continue }
            let cells = cellRects(id)
            guard let all = cells.values.reduce(nil, { $0?.union($1) ?? $1 }) else { continue }
            let frame = all.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
            for x in Set(cells.filter { $0.key.column > 0 }.values.map { $0.minX + 0.5 }) { path.move(to: NSPoint(x: x, y: frame.minY)); path.line(to: NSPoint(x: x, y: frame.maxY)) }
            for y in Set(cells.filter { $0.key.row > 0 }.values.map { $0.minY + 0.5 }) { path.move(to: NSPoint(x: frame.minX, y: y)); path.line(to: NSPoint(x: frame.maxX, y: y)) }
            NSColor.tertiaryLabelColor.setStroke()
            path.stroke()
        }
    }

    private func drawHandles() {
        guard let handles = tableHandles() else { return }
        for (rect, vertical) in [(handles.row, true), (handles.column, false)] {
            theme.nsColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            theme.nsColor.setFill()
            for i in -1...1 {
                let offset = CGFloat(i) * 6
                let center = NSPoint(x: rect.midX + (vertical ? 0 : offset), y: rect.midY + (vertical ? offset : 0))
                NSBezierPath(ovalIn: NSRect(x: center.x - 1.25, y: center.y - 1.25, width: 2.5, height: 2.5)).fill()
            }
        }
    }

    private func openHandle(at point: NSPoint) -> Bool {
        guard let handles = tableHandles() else { return false }
        for (rect, items) in [(handles.row, Self.rowItems), (handles.column, Self.columnItems)] where rect.insetBy(dx: -3, dy: -3).contains(point) {
            tableMenu([items]).popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 4), in: self)
            return true
        }
        return false
    }

    // MARK: Sezioni

    /// Titoli che si possono chiudere: non il titolo della nota, e solo se sotto c'è qualcosa.
    private func hasSection(_ location: Int) -> Bool {
        guard location > 0, location < ns.length else { return false }
        if folded(at: location) != nil { return true }
        let b = block(at: location), next = NSMaxRange(ns.paragraphRange(for: NSRange(location: location, length: 0)))
        guard let level = b.kind.level, b.cell == nil, next < ns.length else { return false }
        let following = block(at: next)
        return following.cell != nil || (following.kind.level ?? .max) > level
    }

    func toggleSection(at location: Int) {
        guard location < ns.length else { return }
        let start = ns.paragraphRange(for: NSRange(location: location, length: 0)).location
        guard hasSection(start) else { return }
        var doc = document
        let i = paragraphIndex(at: start)
        doc.paragraphs[i].block.collapsed.toggle()
        let caret = selectedRange().location
        let end = NSMaxRange(ns.paragraphRange(for: NSRange(location: start, length: 0)))
        restore(doc) { doc.paragraphs[i].block.collapsed && caret >= end ? max(start, end - 1) : caret }
    }

    private func openSections(in range: NSRange) {
        for p in paragraphs(in: range).reversed() where folded(at: p.location) != nil && p.location <= max(range.location, NSMaxRange(range) - 1) {
            if range.location >= p.location || range.length > 0 {
                let keep = selectedRange()
                toggleSection(at: p.location)
                setSelectedRange(NSRange(location: keep.location, length: min(keep.length, ns.length - keep.location)))
            }
        }
    }

    /// Chiude o riapre la sezione in cui si trova il cursore.
    func setSection(collapsed: Bool) {
        let caret = selectedRange().location
        for p in paragraphs(in: NSRange(location: 0, length: ns.length)).reversed() where p.location <= caret && hasSection(p.location) {
            if (folded(at: p.location) != nil) != collapsed { toggleSection(at: p.location) }
            return
        }
    }

    func setAllSections(collapsed: Bool) {
        var doc = document
        for i in doc.paragraphs.indices.dropFirst() where doc.paragraphs[i].block.kind.isHeading {
            doc.paragraphs[i].block.collapsed = collapsed && doc.sectionEnd(i) > i + 1
        }
        guard doc != document else { return }
        rewrite(doc, caretParagraph: 0)
    }

    private func arrowRect(_ line: Line) -> NSRect {
        NSRect(x: line.rect.minX - 17, y: line.baseline - 5 * scale - 7, width: 16, height: 14)
    }

    private func drawArrow(_ location: Int, _ line: Line) {
        let closed = folded(at: location) != nil
        guard closed || hovered == location, hasSection(location) else { return }
        let r = arrowRect(line), arrow = NSBezierPath()
        let points: [(CGFloat, CGFloat)] = closed ? [(-2, -4), (2.5, 0), (-2, 4)] : [(-4, -2), (0, 2.5), (4, -2)]
        for (i, p) in points.enumerated() {
            let point = NSPoint(x: r.midX + p.0, y: r.midY + p.1)
            if i == 0 { arrow.move(to: point) } else { arrow.line(to: point) }
        }
        arrow.lineWidth = 1.8
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        (closed ? theme.nsColor : .secondaryLabelColor).setStroke()
        arrow.stroke()
    }

    /// Inizio del titolo richiudibile alla stessa altezza del puntatore.
    private func heading(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let container = textContainer, ns.length > 0 else { return nil }
        let i = lm.characterIndex(for: NSPoint(x: max(0, point.x - textContainerOrigin.x), y: point.y - textContainerOrigin.y), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let start = ns.paragraphRange(for: NSRange(location: min(i, ns.length - 1), length: 0)).location
        guard hasSection(start), let line = firstLine(start), (line.rect.minY...line.rect.maxY).contains(point.y) else { return nil }
        return start
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hovered != nil { hovered = nil; needsDisplay = true }
        if hoveredCode != nil { hoveredCode = nil; needsDisplay = true }
        overTitle = false
    }

    // MARK: Spostamento e linea divisoria

    /// Sposta il paragrafo insieme alle voci rientrate che ne dipendono. In una tabella sposta la riga.
    func moveItem(_ step: Int) {
        if currentBlock.cell != nil { editTable(.moveRow(step)); return }
        var doc = document
        var entries = doc.visible
        let caret = selectedRange().location
        var i = 0
        for p in paragraphs(in: NSRange(location: 0, length: caret)) where NSMaxRange(p) <= caret && ns.character(at: NSMaxRange(p) - 1) == 10 { i += 1 }
        guard entries.indices.contains(i) else { return }
        func end(_ start: Int) -> Int {
            var e = start + 1
            let b = entries[start].paragraph.block
            while b.kind.isList, e < entries.count, entries[e].paragraph.block.kind.isList, entries[e].paragraph.block.indent > b.indent { e += 1 }
            return e
        }
        let last = end(i), indent = entries[i].paragraph.block.indent
        var target: Int
        if step < 0 {
            target = i - 1
            while target > 0, entries[target].paragraph.block.kind.isList, entries[target].paragraph.block.indent > indent { target -= 1 }
            guard target >= 0, entries[target].paragraph.block.cell == nil else { NSSound.beep(); return }
        } else {
            guard last < entries.count, entries[last].paragraph.block.cell == nil else { NSSound.beep(); return }
            target = i + end(last) - last
        }
        let moving = Array(entries[i..<last])
        entries.removeSubrange(i..<last)
        entries.insert(contentsOf: moving, at: target)
        doc.paragraphs = entries.flatMap { [$0.paragraph] + $0.hidden }
        rewrite(doc, caretParagraph: entries[..<target].reduce(0) { $0 + 1 + $1.hidden.count })
    }

    func insertDivider() {
        guard currentBlock.cell == nil else { NSSound.beep(); return }
        action { placeDivider() }
    }

    private func placeDivider() {
        openSections(in: selectedRange())
        var doc = document
        let i = min(paragraphIndex, doc.paragraphs.count - 1)
        let reuse = doc.paragraphs[i].runs.isEmpty && i > 0
        if reuse { doc.paragraphs.remove(at: i) }
        let at = reuse ? i : i + 1
        doc.paragraphs.insert(Paragraph(block: Block(kind: .divider)), at: at)
        if at + 1 == doc.paragraphs.count { doc.paragraphs.append(Paragraph(block: Block())) }
        rewrite(doc, caretParagraph: at + 1)
    }

    // MARK: Checklist

    enum ChecklistEdit { case checkAll, uncheckAll, checkedToBottom, deleteChecked }

    /// Agisce sull'elenco di voci contigue in cui si trova il cursore, oppure sul primo della nota.
    func editChecklist(_ edit: ChecklistEdit) {
        var doc = document
        let caret = min(paragraphIndex, doc.paragraphs.count - 1)
        guard let start = doc.paragraphs[caret].block.kind == .check ? caret : doc.paragraphs.firstIndex(where: { $0.block.kind == .check }) else { return }
        var first = start, last = start
        while first > 0, doc.paragraphs[first - 1].block.kind == .check { first -= 1 }
        while last + 1 < doc.paragraphs.count, doc.paragraphs[last + 1].block.kind == .check { last += 1 }
        var items = Array(doc.paragraphs[first...last])
        switch edit {
        case .checkAll: for i in items.indices { items[i].block.checked = true }
        case .uncheckAll: for i in items.indices { items[i].block.checked = false }
        case .checkedToBottom, .deleteChecked:
            // Le voci rientrate seguono quella principale da cui dipendono.
            var groups: [[Paragraph]] = []
            for item in items {
                if let head = groups.last?.first, item.block.indent > head.block.indent { groups[groups.count - 1].append(item) } else { groups.append([item]) }
            }
            if case .deleteChecked = edit { items = items.filter { !$0.block.checked } }
            else { items = (groups.filter { !$0[0].block.checked } + groups.filter { $0[0].block.checked }).flatMap { $0 } }
        }
        doc.paragraphs.replaceSubrange(first...last, with: items)
        if doc.paragraphs.isEmpty { doc.paragraphs = [Paragraph(block: Block())] }
        guard doc != document else { return }
        rewrite(doc, caretParagraph: min(first, doc.paragraphs.count - 1))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        if let chip = chip(at: convert(event.locationInWindow, from: nil)) { return chipMenu(chip) }
        let menu = super.menu(for: event)
        if isEditable, isCode(selectedRange().location) {
            let item = NSMenuItem(title: "Linguaggio del codice", action: nil, keyEquivalent: "")
            item.submenu = languageMenu(at: codeAnchor)
            menu?.insertItem(item, at: 0)
            menu?.insertItem(.separator(), at: 1)
        }
        guard isEditable, currentBlock.cell != nil else { return menu }
        let sub = tableMenu([Self.rowItems, Self.columnItems, Self.tableItems])
        let item = NSMenuItem(title: "Tabella", action: nil, keyEquivalent: "")
        item.submenu = sub
        menu?.insertItem(item, at: 0)
        menu?.insertItem(.separator(), at: 1)
        return menu
    }

    // MARK: Appunti e trascinamento

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [Self.fragmentType] + super.writablePasteboardTypes }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let part = text.attributedSubstring(from: selectedRange())
        if type == .string {
            // Le etichette diventano il titolo del file.
            let plain = NSMutableString(string: part.string)
            part.enumerateAttribute(.chip, in: NSRange(location: 0, length: part.length), options: .reverse) { value, r, _ in
                if let link = value as? Link { plain.replaceCharacters(in: r, with: describe(link).title) }
            }
            return pboard.setString(plain as String, forType: .string)
        }
        guard type == Self.fragmentType else { return super.writeSelection(to: pboard, type: type) }
        let last = selectedRange().length > 0 ? block(at: NSMaxRange(selectedRange()) - 1) : Block()
        guard let data = try? JSONEncoder().encode(RichText.document(part, tail: last)) else { return false }
        return pboard.setData(data, forType: type)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [Self.fragmentType, .fileURL, .URL, .png, .tiff] + super.readablePasteboardTypes.filter { ![.fileURL, .URL, .png, .tiff].contains($0) }
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if let data = pboard.data(forType: Self.fragmentType), let doc = try? JSONDecoder().decode(NoteDocument.self, from: data) {
            insert(doc)
            return true
        }
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { insertFiles(urls); return true }
        if let link = Link.dropped(pboard, describe: describe) { insertLink(link); return true }
        if let string = pboard.string(forType: .string) {
            if type != .string, let rich = richText(pboard) { insert(rich) } else { insert(plain(string)) }
            return true
        }
        if let data = pboard.data(forType: .png) { insertFile(data, named: "Immagine.png"); return true }
        if let data = pboard.data(forType: .tiff), let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            insertFile(png, named: "Immagine.png")
            return true
        }
        return false
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if let s = NSPasteboard.general.string(forType: .string) { insert(plain(s)) }
    }

    func copyMarkdown() {
        let sel = selectedRange()
        guard sel.length > 0 else { NSSound.beep(); return }
        let part = RichText.document(text.attributedSubstring(from: sel), tail: Block())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Markdown.export(part), forType: .string)
    }

    func pasteMarkdown() {
        if let s = NSPasteboard.general.string(forType: .string) { insert(Markdown.parse(s)) }
    }

    private func plain(_ s: String) -> NoteDocument {
        let lines = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        return NoteDocument(paragraphs: lines.map { Paragraph(.body, $0) })
    }

    /// Dal testo formattato di altre app si conservano grassetto, corsivo, sottolineato, barrato e link.
    private func richText(_ pboard: NSPasteboard) -> NoteDocument? {
        guard let data = pboard.data(forType: .rtf), let source = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
        let copy = NSMutableAttributedString(string: source.string)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { a, r, _ in
            var style = Inline()
            let traits = (a[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            style.bold = traits.contains(.bold)
            style.italic = traits.contains(.italic)
            style.underline = (a[.underlineStyle] as? Int ?? 0) != 0 && a[.link] == nil
            style.strike = (a[.strikethroughStyle] as? Int ?? 0) != 0
            copy.addAttribute(.inline, value: style, range: r)
            if let link = a[.link] { copy.addAttribute(.link, value: link, range: r) }
        }
        return RichText.document(copy, tail: Block())
    }

    private func insert(_ fragment: NoteDocument) { action { place(fragment) } }

    private func place(_ fragment: NoteDocument) {
        openSections(in: selectedRange())
        var fragment = fragment
        for i in fragment.paragraphs.indices { fragment.paragraphs[i].block.collapsed = false }
        let sel = selectedRange(), current = currentBlock
        guard !breaksTable(sel) else { NSSound.beep(); return }
        let known = Set(document.files)
        var tables: [UUID: UUID] = [:]
        let partialTable = fragment.paragraphs.last?.block.cell != nil
        for i in fragment.paragraphs.indices {
            // Un allegato copiato da un'altra nota non esiste qui: resta il suo nome come testo.
            fragment.paragraphs[i].runs = fragment.paragraphs[i].runs.map { run in
                guard let file = run.file, !known.contains(file) else { return run }
                return Run(text: file)
            }
            if current.cell != nil { fragment.paragraphs[i].block = current }
            else if let cell = fragment.paragraphs[i].block.cell {
                let id = tables[cell.table] ?? UUID()
                tables[cell.table] = id
                if partialTable { fragment.paragraphs[i].block.cell = nil } else { fragment.paragraphs[i].block.cell?.table = id }
            }
        }
        let atStart = isTail(sel.location) || ns.paragraphRange(for: NSRange(location: sel.location, length: 0)).location == sel.location
        let single = fragment.paragraphs.count == 1
        if fragment.paragraphs[0].block.cell != nil, current.cell == nil, !atStart { fragment.paragraphs.insert(Paragraph(block: current), at: 0) }
        else if fragment.paragraphs[0].block.cell == nil, !atStart || single && fragment.paragraphs[0].block.kind == .body { fragment.paragraphs[0].block = current }
        let wasTail = isTail(sel.location)
        let new = RichText.attributed(fragment, scale: scale, attachment: loadAttachment)
        replace(sel, with: new, tail: wasTail ? fragment.paragraphs.last?.block : nil)
        setSelectedRange(NSRange(location: sel.location + new.length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    func insertFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            guard !isDirectory.boolValue, let data = try? Data(contentsOf: url) else { NSSound.beep(); continue }
            insertFile(data, named: url.lastPathComponent)
        }
    }

    private func insertFile(_ data: Data, named name: String) {
        guard let stored = storeFile(data, name) else { NSSound.beep(); return }
        var a = RichText.attributes(currentBlock, Inline(), table: table(at: min(selectedRange().location, max(0, ns.length - 1))), scale: scale)
        a[.file] = stored
        a[.attachment] = loadAttachment(stored)
        let sel = selectedRange()
        guard !breaksTable(sel) else { NSSound.beep(); return }
        replace(sel, with: NSAttributedString(string: "\u{FFFC}", attributes: a))
        setSelectedRange(NSRange(location: sel.location + 1, length: 0))
    }

    // MARK: Disegno degli indicatori

    private struct Line { var rect: NSRect; var baseline: CGFloat }

    /// Prima riga del paragrafo, in coordinate della vista.
    private func firstLine(_ location: Int) -> Line? {
        guard let lm = layoutManager else { return nil }
        let o = textContainerOrigin
        if isTail(location) {
            let r = lm.extraLineFragmentRect
            guard r.height > 0 else { return nil }
            let font = RichText.font(tail.kind, Inline(), scale: scale)
            return Line(rect: r.offsetBy(dx: o.x, dy: o.y), baseline: r.maxY + o.y + font.descender)
        }
        let glyph = lm.glyphIndexForCharacter(at: location)
        let r = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return Line(rect: r.offsetBy(dx: o.x, dy: o.y), baseline: r.minY + o.y + lm.location(forGlyphAt: glyph).y)
    }

    func checkboxCenter(at location: Int) -> NSPoint? {
        firstLine(location).map { let r = markerRect(block(at: location), $0); return NSPoint(x: r.midX, y: r.midY) }
    }

    private func markerRect(_ block: Block, _ line: Line) -> NSRect {
        let x = line.rect.minX + (textContainer?.lineFragmentPadding ?? 0) + RichText.leading(block, scale: scale)
        let font = RichText.font(block.kind, Inline(), scale: scale)
        let side = 17 * scale
        return NSRect(x: x, y: line.baseline - font.capHeight / 2 - side / 2, width: side, height: side)
    }

    /// Numero progressivo nell'elenco: riparte dopo un paragrafo di altro tipo allo stesso livello.
    private func ordinal(_ location: Int, _ block: Block) -> Int {
        var n = 1, at = location
        while at > 0 {
            at = ns.paragraphRange(for: NSRange(location: at - 1, length: 0)).location
            let b = self.block(at: at)
            if b.cell != block.cell || b.indent < block.indent { break }
            if b.indent > block.indent { continue }
            if b.kind != .number { break }
            n += 1
        }
        return n
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let lm = layoutManager, let container = textContainer else { return }
        let o = textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -o.x, dy: -o.y), in: container)
        let visible = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        drawHighlights(in: visible, lm, container)
        drawCode(in: visible)
        drawQuotes(in: visible)
        drawTables(in: visible)
        for p in paragraphs(in: visible) {
            guard let line = firstLine(p.location) else { continue }
            let b = block(at: p.location)
            if b.kind == .divider {
                NSColor.tertiaryLabelColor.setFill()
                NSRect(x: line.rect.minX + container.lineFragmentPadding, y: line.rect.midY.rounded(), width: line.rect.width - 2 * container.lineFragmentPadding, height: 1).fill()
            }
            drawArrow(p.location, line)
            drawMarker(b, line, p.location)
        }
        if isTail(ns.length), let line = firstLine(ns.length) { drawMarker(tail, line, ns.length) }
        drawHandles()
        drawIcon()
    }

    // MARK: Icona della nota

    /// Spazio che l'icona occupa all'inizio del titolo. Sposta solo quel paragrafo: margini e resto della nota non cambiano.
    private func iconIndent(_ first: Block) -> CGFloat {
        guard let size = iconImage(24 * scale)?.size, first.cell == nil, !first.quote, first.kind == .body || first.kind.isHeading else { return 0 }
        return size.width + 9 * scale
    }

    /// All'inizio del titolo se c'è un'icona. Il segno "+" sta invece nel margine, come le frecce delle sezioni.
    func iconRect() -> NSRect? {
        guard let line = firstLine(0) else { return nil }
        let first = block(at: 0), indent = iconIndent(first), height = 28 * scale
        let middle = line.baseline - RichText.font(first.kind, Inline(), scale: scale).capHeight / 2
        let left = line.rect.minX + (textContainer?.lineFragmentPadding ?? 0)
        guard indent > 0 else { return NSRect(x: left - 31, y: middle - 12, width: 26, height: 24) }
        var x = left
        // Con un titolo centrato l'icona resta accanto al testo.
        if ns.length > 0, let lm = layoutManager { x = line.rect.minX + lm.location(forGlyphAt: lm.glyphIndexForCharacter(at: 0)).x - indent }
        return NSRect(x: x, y: middle - height / 2, width: indent - 9 * scale, height: height)
    }

    private func iconImage(_ size: CGFloat, color: NSColor = .labelColor) -> NSImage? {
        guard let icon else { return nil }
        return symbol(icon.symbol, size, color)
    }

    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium).applying(.init(paletteColors: [color])))
    }

    private func drawIcon() {
        guard icon != nil || (overTitle && isEditable), let box = iconRect() else { return }
        let inline = iconIndent(block(at: 0)) > 0
        guard let image = icon == nil ? symbol("plus.circle", 17, .tertiaryLabelColor) : iconImage(inline ? 24 * scale : 17, color: (iconColor ?? theme).nsColor) else { return }
        let fit = min(1, box.width / image.size.width, box.height / image.size.height)
        let size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
        image.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawHighlights(in range: NSRange, _ lm: NSLayoutManager, _ container: NSTextContainer) {
        // Tratti vicini dello stesso colore formano un'unica fascia, anche se cambia il grassetto.
        var spans: [(NSRange, Highlight)] = []
        text.enumerateAttribute(.inline, in: range) { value, r, _ in
            guard let color = (value as? Inline)?.highlight else { return }
            if let last = spans.last, last.1 == color, NSMaxRange(last.0) == r.location { spans[spans.count - 1].0.length += r.length }
            else { spans.append((r, color)) }
        }
        let o = textContainerOrigin
        for (span, color) in spans {
            color.color.setFill()
            lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(forCharacterRange: span, actualCharacterRange: nil)) { _, _, _, lineGlyphs, _ in
                var part = NSIntersectionRange(lm.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil), span)
                while part.length > 0, [10, 32, 0x2028].contains(self.ns.character(at: NSMaxRange(part) - 1)) { part.length -= 1 }
                guard part.length > 0 else { return }
                let partGlyphs = lm.glyphRange(forCharacterRange: part, actualCharacterRange: nil)
                let box = lm.boundingRect(forGlyphRange: partGlyphs, in: container)
                let line = lm.lineFragmentRect(forGlyphAt: partGlyphs.location, effectiveRange: nil)
                let baseline = line.minY + lm.location(forGlyphAt: partGlyphs.location).y
                let font = self.text.attribute(.font, at: part.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
                let top = baseline - font.ascender - 0.5, height = font.ascender - font.descender + 1
                let rect = NSRect(x: box.minX + o.x - 2, y: top + o.y, width: box.width + 4, height: height)
                NSBezierPath(roundedRect: rect, xRadius: 4 * self.scale, yRadius: 4 * self.scale).fill()
            }
        }
    }

    /// Righe monospaziate consecutive stanno in un solo riquadro.
    private struct CodeBox { var range: NSRange; var rect: NSRect }

    private func codeBoxes(in range: NSRange) -> [CodeBox] {
        guard let lm = layoutManager, let container = textContainer else { return [] }
        return codeRanges(in: range).compactMap { code in
            guard let top = firstLine(code.location) else { return nil }
            let glyph = lm.glyphIndexForCharacter(at: NSMaxRange(code) - 1), font = RichText.font(.mono, Inline(), scale: scale)
            let start = top.baseline - font.ascender - 5 * scale
            let end = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + lm.location(forGlyphAt: glyph).y + textContainerOrigin.y - font.descender + 5 * scale
            let pad = container.lineFragmentPadding
            return CodeBox(range: code, rect: NSRect(x: top.rect.minX + pad, y: start, width: top.rect.width - 2 * pad, height: end - start))
        }
    }

    private func codeBox(at point: NSPoint) -> CodeBox? {
        guard let lm = layoutManager, let container = textContainer, ns.length > 0 else { return nil }
        let o = textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect: NSRect(x: 0, y: point.y - o.y - 12, width: container.size.width, height: 24), in: container)
        return codeBoxes(in: lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)).first { $0.rect.contains(point) }
    }

    /// Nome del linguaggio nell'angolo del riquadro. Se non è stato scelto compare solo quando serve: puntatore o cursore nel codice.
    private func languageLabel(_ code: CodeBox) -> (text: NSAttributedString, rect: NSRect)? {
        let language = language(of: code.range), caret = selectedRange().location
        let active = isEditable && (hoveredCode == code.range.location || (window?.firstResponder === self && caret >= code.range.location && caret < NSMaxRange(code.range)))
        guard language != nil || active else { return nil }
        let string = NSAttributedString(string: (language?.label ?? "Linguaggio") + (isEditable ? " ⌄" : ""), attributes: [
            .font: NSFont.systemFont(ofSize: 10 * scale, weight: .medium), .foregroundColor: active ? NSColor.secondaryLabelColor : .tertiaryLabelColor,
        ])
        let size = string.size()
        return (string, NSRect(x: code.rect.maxX - size.width - 14 * scale, y: code.rect.minY + 3 * scale, width: size.width + 10 * scale, height: size.height + 5 * scale))
    }

    func languageLabelRects() -> [NSRect] { codeBoxes(in: NSRange(location: 0, length: ns.length)).compactMap { languageLabel($0)?.rect } }

    private func drawCode(in range: NSRange) {
        for code in codeBoxes(in: range) {
            NSColor.systemFill.setFill()
            NSBezierPath(roundedRect: code.rect, xRadius: 5, yRadius: 5).fill()
            if let label = languageLabel(code) { label.text.draw(at: NSPoint(x: label.rect.minX + 5 * scale, y: label.rect.minY + 2.5 * scale)) }
        }
    }

    /// Barre delle citazioni: una sola per i paragrafi vicini, grigia con qualsiasi tema.
    func quoteBars(in range: NSRange) -> [NSRect] {
        guard let lm = layoutManager else { return [] }
        func bar(_ block: Block, _ line: Line, bottom: CGFloat) -> NSRect {
            let x = line.rect.minX + (textContainer?.lineFragmentPadding ?? 0) + CGFloat(block.indent) * RichText.indentStep * scale
            let top = line.baseline - RichText.font(block.kind, Inline(), scale: scale).ascender - 2.5 * scale
            return NSRect(x: x, y: top, width: 3 * scale, height: bottom - top)
        }
        func bottom(_ kind: Block.Kind, _ baseline: CGFloat) -> CGFloat { baseline - RichText.font(kind, Inline(), scale: scale).descender + 2.5 * scale }
        var out: [NSRect] = groups(in: range, where: { self.block(at: $0).quote }) { $0.cell == $1.cell && $0.indent == $1.indent }.compactMap { quote in
            guard let line = firstLine(quote.location) else { return nil }
            let glyph = lm.glyphIndexForCharacter(at: NSMaxRange(quote) - 1)
            let baseline = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + lm.location(forGlyphAt: glyph).y + textContainerOrigin.y
            return bar(block(at: quote.location), line, bottom: bottom(block(at: NSMaxRange(quote) - 1).kind, baseline))
        }
        // Anche la riga vuota in fondo alla nota, dove si sta per scrivere.
        if isTail(ns.length), tail.quote, let line = firstLine(ns.length) {
            let last = bar(tail, line, bottom: bottom(tail.kind, line.baseline))
            if ns.length > 0, block(at: ns.length - 1).quote, block(at: ns.length - 1).indent == tail.indent, let previous = out.last { out[out.count - 1] = previous.union(last) }
            else { out.append(last) }
        }
        return out
    }

    private func drawQuotes(in range: NSRange) {
        NSColor.tertiaryLabelColor.setFill()
        for bar in quoteBars(in: range) { NSBezierPath(roundedRect: bar, xRadius: bar.width / 2, yRadius: bar.width / 2).fill() }
    }

    private func drawMarker(_ block: Block, _ line: Line, _ location: Int) {
        guard block.kind.isList else { return }
        let box = markerRect(block, line)
        let string: String
        switch block.kind {
        case .check:
            let circle = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            circle.lineWidth = 1.4 * scale
            guard block.checked else { NSColor.tertiaryLabelColor.setStroke(); circle.stroke(); return }
            theme.nsColor.setFill()
            circle.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + box.width * 0.28, y: box.minY + box.height * 0.52))
            tick.line(to: NSPoint(x: box.minX + box.width * 0.44, y: box.minY + box.height * 0.68))
            tick.line(to: NSPoint(x: box.minX + box.width * 0.73, y: box.minY + box.height * 0.34))
            tick.lineWidth = 1.8 * scale
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            theme.onColor.setStroke()
            tick.stroke()
            return
        case .number: string = "\(ordinal(location, block))."
        case .dash: string = "–"
        default:
            let middle = line.baseline - RichText.font(.body, Inline(), scale: scale).xHeight / 2 - 0.5, side = 5 * scale
            NSColor.secondaryLabelColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: box.minX + 5 * scale, y: middle - side / 2, width: side, height: side)).fill()
            return
        }
        let font = RichText.font(.body, Inline(), scale: scale)
        let s = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        s.draw(with: NSPoint(x: box.minX + 2 * scale, y: line.baseline).rect, options: [])
    }

    private func checkbox(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let container = textContainer else { return nil }
        if isTail(ns.length), tail.kind == .check, let line = firstLine(ns.length), markerRect(tail, line).insetBy(dx: -4, dy: -4).contains(point) { return ns.length }
        guard ns.length > 0 else { return nil }
        let o = textContainerOrigin
        let i = lm.characterIndex(for: NSPoint(x: point.x - o.x, y: point.y - o.y), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let start = ns.paragraphRange(for: NSRange(location: min(i, ns.length - 1), length: 0)).location
        let b = block(at: start)
        guard b.kind == .check, let line = firstLine(start), markerRect(b, line).insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        return start
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let location = checkbox(at: point) { toggleCheck(at: location); return }
        if openHandle(at: point) { return }
        if event.clickCount == 1, event.modifierFlags.isDisjoint(with: [.shift, .control]), let chip = chip(at: point) { openLink(chip.link, event.modifierFlags.contains(.command)); return }
        if isEditable, let box = iconRect(), box.contains(point) { chooseIcon(box); return }
        if isEditable, let code = codeBox(at: point), let label = languageLabel(code)?.rect, label.contains(point) {
            showMenu(languageMenu(at: code.range.location), NSPoint(x: label.minX, y: label.maxY + 4))
            return
        }
        if let start = heading(at: point), let line = firstLine(start), arrowRect(line).insetBy(dx: -3, dy: -3).contains(point) { toggleSection(at: start); return }
        if event.clickCount == 2, let lm = layoutManager, let container = textContainer, ns.length > 0 {
            let i = lm.characterIndex(for: NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
            if i < ns.length, let file = text.attribute(.file, at: i, effectiveRange: nil) as? String { openFile(file); return }
        }
        if !event.modifierFlags.contains(.shift), let spot = emptyCellSpot(at: point) { trackSelection(from: spot); return }
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let under = heading(at: point)
        if under != hovered { hovered = under; needsDisplay = true }
        let box = isEditable ? iconRect() : nil
        overTitle = box.map { ($0.minY...$0.maxY).contains(point.y) } ?? false
        if let box, box.contains(point) { NSCursor.pointingHand.set(); return }
        let code = isEditable ? codeBox(at: point) : nil
        if code?.range.location != hoveredCode { hoveredCode = code?.range.location; needsDisplay = true }
        if let code, languageLabel(code)?.rect.contains(point) == true { NSCursor.pointingHand.set(); return }
        if let under, let line = firstLine(under), arrowRect(line).contains(point) { NSCursor.pointingHand.set(); return }
        let onHandle = tableHandles().map { $0.row.contains(point) || $0.column.contains(point) } ?? false
        if onHandle || checkbox(at: point) != nil || chip(at: point) != nil { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }
}

private extension NSPoint {
    var rect: NSRect { NSRect(origin: self, size: .zero) }
}

/// Voce di menu con la sua azione.
final class BlockMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

extension Link {
    /// Un file trascinato dall'elenco delle note oppure un'email trascinata da Mail.
    @MainActor static func dropped(_ pboard: NSPasteboard, describe: (Link) -> ChipLook) -> Link? {
        let text = pboard.string(forType: .string) ?? ""
        if text.count == 36, let id = UUID(uuidString: text) {
            // Solo se il file esiste: un codice qualunque resta testo.
            let link = Link(url: address(id), title: ""), title = describe(link).title
            return title.isEmpty ? nil : Link(url: link.url, title: title)
        }
        if let url = pboard.string(forType: .URL) ?? (isChip(text) ? text : nil), isChip(url) {
            let name = pboard.string(forType: NSPasteboard.PasteboardType("public.url-name")) ?? (isMail(url) ? "Email" : "")
            let link = Link(url: url, title: name)
            return Link(url: url, title: describe(link).title)
        }
        return nil
    }
}
