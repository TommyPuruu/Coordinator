import AppKit
import SwiftUI

/// Campo in cui si scrive il Typst di un blocco. Le frecce e ⌫ ai bordi passano ai blocchi vicini, così la pagina si comporta come un testo unico.
final class MathTextView: NSTextView {
    weak var page: MathController?
    var block = UUID()
    private var pending: Int?

    static func make(_ page: MathController, _ block: UUID) -> MathTextView {
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let view = MathTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)
        view.page = page
        view.block = block
        view.pending = page.caret
        view.isRichText = false
        view.allowsUndo = false
        view.drawsBackground = false
        view.isVerticallyResizable = false
        view.textContainerInset = NSSize(width: 10, height: 8)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel("Testo del blocco, in Typst")
        page.textView = view
        return view
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let caret = pending else { return }
        pending = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, page?.editing == block, let window else { return }
            page?.textView = self
            window.makeFirstResponder(self)
            place(caret)
        }
    }

    /// Uscire dal campo chiude il blocco, se non se ne è già aperto un altro.
    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.firstResponder !== self, page?.editing == block else { return }
                page?.endEditing()
            }
        }
        return ok
    }

    func place(_ caret: Int) {
        setSelectedRange(NSRange(location: min(max(caret, 0), (string as NSString).length), length: 0))
        scrollRangeToVisible(selectedRange())
    }

    /// Cambia il testo da fuori (annulla, un simbolo in un blocco vuoto).
    func show(_ text: String, caret: Int? = nil) {
        guard string != text || caret != nil else { return }
        let at = selectedRange().location
        if string != text { string = text; colorize() }
        place(caret ?? at)
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 30 }
        if frame.width != width { setFrameSize(NSSize(width: width, height: frame.height)) }
        layoutManager.ensureLayout(for: textContainer)
        let line = layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: 13))
        return ceil(max(layoutManager.usedRect(for: textContainer).height, line)) + textContainerInset.height * 2
    }

    override func didChangeText() {
        super.didChangeText()
        colorize()
        page?.write(string, in: block, caret: selectedRange().location)
    }

    @objc func undo(_ sender: Any?) { page?.undo() }
    @objc func redo(_ sender: Any?) { page?.redo() }

    // MARK: Coppie e simboli

    private static let pairs: [String: String] = ["$": "$", "(": ")", "[": "]", "{": "}"]

    private func character(_ i: Int) -> String? {
        let s = string as NSString
        return i >= 0 && i < s.length ? s.substring(with: NSRange(location: i, length: 1)) : nil
    }

    /// Dentro una formula? Conta i $ prima del cursore, tranne quelli preceduti da una barra inversa.
    private var inMath: Bool {
        let s = (string as NSString).substring(to: selectedRange().location)
        return s.replacingOccurrences(of: "\\$", with: "").count { $0 == "$" } % 2 == 1
    }

    override func insertText(_ value: Any, replacementRange: NSRange) {
        guard let typed = value as? String, typed.count == 1, replacementRange.location == NSNotFound, !hasMarkedText() else { return super.insertText(value, replacementRange: replacementRange) }
        let range = selectedRange(), next = character(NSMaxRange(range))
        // Un segno di chiusura già scritto dall'app si scavalca.
        if range.length == 0, next == typed, typed == "$" ? inMath : Self.pairs.values.contains(typed) { return setSelectedRange(NSRange(location: range.location + 1, length: 0)) }
        if range.length == 0, typed == "$", inMath, next == " ", character(range.location + 1) == "$" { return setSelectedRange(NSRange(location: range.location + 2, length: 0)) }
        guard let close = Self.pairs[typed], character(range.location - 1) != "\\", range.length > 0 || next == nil || " \n)]}$,;".contains(next!), !(typed == "$" && inMath) else {
            return super.insertText(value, replacementRange: replacementRange)
        }
        let chosen = (string as NSString).substring(with: range)
        // In un blocco vuoto il dollaro comincia una formula in evidenza, che in Typst ha gli spazi ai lati.
        let space = typed == "$" && string.allSatisfy(\.isWhitespace) ? " " : ""
        super.insertText(typed + space + chosen + space + close, replacementRange: replacementRange)
        let start = range.location + 1 + space.utf16.count
        setSelectedRange(NSRange(location: start, length: range.length))
    }

    func insert(_ symbol: MathSymbol) {
        window?.makeFirstResponder(self)
        let range = selectedRange(), chosen = (string as NSString).substring(with: range)
        var text = symbol.text
        if symbol.isBlock {
            // Un blocco nuovo comincia dopo quello che si sta scrivendo.
            guard string.allSatisfy(\.isWhitespace) else { page?.append(text.replacingOccurrences(of: MathSymbol.cursor, with: ""), caret: (text as NSString).range(of: MathSymbol.cursor).location); return }
        } else if !inMath { text = string.allSatisfy(\.isWhitespace) ? "$ \(text) $" : "$\(text.trimmingCharacters(in: .whitespaces))$" }
        // Due nomi attaccati ne farebbero uno solo: "alpha" dopo "x" ha bisogno di uno spazio.
        if inMath, text.first?.isLetter == true, let before = character(range.location - 1)?.first, before.isLetter || before.isNumber { text = " " + text }
        let hole = (text as NSString).range(of: MathSymbol.cursor)
        super.insertText(text.replacingOccurrences(of: MathSymbol.cursor, with: chosen), replacementRange: range)
        if hole.location != NSNotFound { setSelectedRange(NSRange(location: range.location + hole.location + (chosen as NSString).length, length: 0)) }
    }

    /// Grassetto e corsivo di Typst attorno al testo selezionato.
    func wrap(_ mark: String) {
        let range = selectedRange(), chosen = (string as NSString).substring(with: range)
        super.insertText(mark + chosen + mark, replacementRange: range)
        setSelectedRange(NSRange(location: range.location + 1, length: range.length))
    }

    // MARK: Tasti

    private func isOnEdge(_ down: Bool) -> Bool {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return true }
        let caret = selectedRange().location, length = (string as NSString).length
        if string.hasSuffix("\n"), caret == length { return down }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = min(layoutManager.glyphIndexForCharacter(at: min(caret, length - 1)), layoutManager.numberOfGlyphs - 1)
        var line = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return down ? NSMaxRange(line) >= layoutManager.numberOfGlyphs && !string.hasSuffix("\n") : line.location == 0
    }

    override func doCommand(by selector: Selector) {
        let range = selectedRange(), length = (string as NSString).length
        switch selector {
        case #selector(moveUp(_:)) where range.length == 0 && isOnEdge(false): page?.move(from: block, by: -1)
        case #selector(moveDown(_:)) where range.length == 0 && isOnEdge(true): page?.move(from: block, by: 1)
        case #selector(moveLeft(_:)) where range.length == 0 && range.location == 0: page?.move(from: block, by: -1)
        case #selector(moveRight(_:)) where range.length == 0 && range.location == length: page?.move(from: block, by: 1)
        case #selector(deleteBackward(_:)) where range.length == 0 && range.location == 0: page?.mergeBack(block)
        case #selector(deleteBackward(_:)) where range.length == 0 && Self.pairs[character(range.location - 1) ?? ""].map { $0 == character(range.location) } == true:
            super.insertText("", replacementRange: NSRange(location: range.location - 1, length: 2))
        case #selector(insertTab(_:)):
            // Tab esce dalla parentesi o dalla formula che si sta scrivendo.
            var i = range.location
            while let c = character(i), ")]}/($ ".contains(c), i < range.location + 2 { i += 1; if ")]}($".contains(c) { break } }
            if range.length == 0, i > range.location { setSelectedRange(NSRange(location: i, length: 0)) } else { super.insertText("  ", replacementRange: range) }
        case #selector(cancelOperation(_:)): page?.endEditing()
        default: super.doCommand(by: selector)
        }
    }

    // MARK: Colori

    private static let functions = try! NSRegularExpression(pattern: "#[\\p{L}_][\\p{L}\\p{N}_.-]*|(?<!\\\\)\\$|^=+ ")
    private static let quiet = try! NSRegularExpression(pattern: "\"(?:[^\"\\\\\\n]|\\\\.)*\"|(?<!:)//[^\\n]*")

    func colorize() {
        guard let layoutManager else { return }
        let all = NSRange(location: 0, length: (string as NSString).length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        for m in Self.functions.matches(in: string, range: all) { layoutManager.addTemporaryAttribute(.foregroundColor, value: insertionPointColor ?? .textColor, forCharacterRange: m.range) }
        for m in Self.quiet.matches(in: string, range: all) { layoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, forCharacterRange: m.range) }
    }
}

struct MathEditor: NSViewRepresentable {
    let page: MathController
    let block: MathPage.Block
    let size: Double
    @Environment(\.theme) private var theme

    func makeNSView(context: Context) -> MathTextView {
        let view = MathTextView.make(page, block.id)
        view.string = block.text
        return view
    }

    func updateNSView(_ view: MathTextView, context: Context) {
        view.font = .monospacedSystemFont(ofSize: size, weight: .regular)
        view.textColor = .textColor
        view.insertionPointColor = theme.textColor
        view.show(block.text)
        view.colorize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MathTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(for: width))
    }
}
