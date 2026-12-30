import AppKit
import Observation

/// Collega una pagina matematica all'interfaccia: il blocco che si sta scrivendo, la composizione con Typst e i grafici.
@MainActor @Observable
final class MathController: PageController {
    /// Blocco di cui si vede il testo. Gli altri si vedono composti.
    private(set) var editing: UUID?
    private(set) var pages: [String: TypstEngine.Page] = [:]
    private(set) var problems: [String: String] = [:]
    private(set) var failure: String?
    /// Vero dopo la prima composizione: prima il testo grezzo comparirebbe per un attimo.
    private(set) var isReady = false
    /// Grafico appena creato: il cursore va nella sua prima funzione.
    var newGraph: UUID?
    /// Vero mentre si sceglie il file da collegare, dal menu Formato.
    var isLinking = false
    var look = TypstSource.Look() { didSet { if look != oldValue { compose() } } }

    /// Dove mettere il cursore quando il campo del blocco compare.
    @ObservationIgnored var caret = Int.max
    @ObservationIgnored weak var textView: MathTextView?
    @ObservationIgnored private var composing = false
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var ready = Ready()
    /// Tempo minimo tra due avvii del compilatore. Il primo parte subito; con il risparmio energetico si aspetta di più.
    private static var pause: Duration { .milliseconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 250 : 100) }

    var math: MathPage { document.math ?? MathPage() }
    var blocks: [MathPage.Block] { math.blocks }

    /// Spostare un grafico o spuntare un'opzione non cambia nulla di ciò che compone Typst.
    override func documentChanged(from old: NoteDocument) {
        func texts(_ d: NoteDocument) -> [[String]] { (d.math?.blocks ?? []).map { [$0.id.uuidString, $0.text] + ($0.graph?.items.flatMap { [$0.id.uuidString, $0.text] } ?? []) } }
        if texts(old) != texts(document) { compose() }
    }
    override func forgetMissing() { if math.index(editing) == nil { editing = nil } }
    override func finish() { endEditing(); super.finish() }

    func edit(_ key: String? = nil, undoable: Bool = true, _ work: (inout MathPage) -> Void) {
        change(key, undoable: undoable) { d in
            var math = d.math ?? MathPage()
            work(&math)
            d.math = math
        }
    }

    // MARK: Composizione

    nonisolated static func key(_ block: UUID, _ item: UUID? = nil) -> String { block.uuidString + (item.map { "/" + $0.uuidString } ?? "") }

    /// Una composizione per volta: se nel frattempo il testo cambia, si ricomincia appena finita.
    private func compose() {
        stale = true
        guard !composing else { return }
        composing = true
        Task {
            while stale {
                stale = false
                let start = ContinuousClock.now
                let (made, now) = await Self.compose(current, look, ready)
                ready = now
                // Un blocco con un errore tiene l'ultimo aspetto riuscito.
                let new = made.pages.merging(pages.filter { made.problems[$0.key] != nil || made.failure != nil }) { new, _ in new }
                if new.count != pages.count || new.contains(where: { pages[$0.key]?.page !== $0.value.page }) { pages = new }
                if problems != made.problems { problems = made.problems }
                if failure != made.failure { failure = made.failure }
                if !isReady { isReady = true }
                if now.ran { try? await Task.sleep(until: start + Self.pause) }
            }
            composing = false
        }
    }

    /// Pezzi già composti, per testo. Chi scrive in un blocco non fa rifare gli altri.
    private struct Ready: Sendable {
        var look = TypstSource.Look()
        var pages: [String: TypstEngine.Page] = [:]
        var problems: [String: String] = [:]
        /// Se l'ultima volta è servito il compilatore.
        var ran = false
    }

    /// I blocchi con i titoli attuali dei file collegati.
    private var current: [MathPage.Block] {
        blocks.map { block in
            var block = block
            block.text = Link.refreshed(typst: block.text) { library.note($0)?.displayTitle }
            return block
        }
    }

    /// Il titolo di un file collegato può essere cambiato.
    func refreshLinks() { if blocks.contains(where: { $0.text.contains(Link.scheme + "://") }) { compose() } }

    /// Mette un collegamento dove si sta scrivendo, o in un blocco nuovo.
    func insert(_ link: Link) {
        guard isEditable else { return }
        if let textView, editing != nil { textView.insertText(link.typst + " ", replacementRange: textView.selectedRange()) } else { append(link.typst + " ") }
    }

    @concurrent private nonisolated static func compose(_ blocks: [MathPage.Block], _ look: TypstSource.Look, _ ready: Ready) async -> (TypstEngine.Composition, Ready) {
        let results = MathSolver.results(blocks)
        let slots = blocks.flatMap { block -> [TypstSource.Slot] in
            guard let graph = block.graph else { return [.init(key: key(block.id), text: TypstSource.answered(block.text, results[block.id]))] }
            return graph.items.filter { !$0.text.isEmpty }.map { .init(key: key(block.id, $0.id), text: "#text(top-edge: \"bounds\", bottom-edge: \"bounds\", $\($0.text)$)") }
        }
        // Una definizione (`#let`, `#set`) vale anche per i blocchi dopo: in quel caso si compone tutto insieme.
        guard slots.allSatisfy({ TypstSource.standsAlone($0.text) }) else { return (await TypstEngine.compose(slots, look), Ready(look: look, ran: true)) }
        var now = Ready(look: look), missing: [TypstSource.Slot] = [], out = TypstEngine.Composition()
        for text in Set(slots.map(\.text)) {
            if ready.look == look, let page = ready.pages[text] { now.pages[text] = page }
            else if ready.look == look, let problem = ready.problems[text] { now.problems[text] = problem }
            else { missing.append(.init(key: text, text: text)) }
        }
        if !missing.isEmpty {
            now.ran = true
            let made = await TypstEngine.compose(missing, look)
            now.pages.merge(made.pages) { _, new in new }
            now.problems.merge(made.problems) { _, new in new }
            out.failure = made.failure
        }
        for slot in slots { out.pages[slot.key] = now.pages[slot.text]; out.problems[slot.key] = now.problems[slot.text] }
        return (out, now)
    }

    // MARK: Scrittura

    func begin(_ id: UUID, caret: Int = .max) {
        guard isEditable, editing != id, math.blocks.first(where: { $0.id == id })?.graph == nil else { return }
        dropBlank()
        // In un blocco che è una sola formula il cursore parte dentro, prima del dollaro finale.
        let text = blocks.first { $0.id == id }?.text ?? ""
        self.caret = caret == .max && text.hasPrefix("$ ") && text.hasSuffix(" $") && text.utf16.count > 3 ? text.utf16.count - 2 : caret
        editing = id
    }

    func endEditing() { dropBlank(); editing = nil }

    /// Un blocco lasciato vuoto sparisce.
    private func dropBlank() {
        guard let i = math.index(editing), blocks[i].isBlank else { return }
        let id = blocks[i].id
        edit(undoable: false) { $0.blocks.removeAll { $0.id == id } }
    }

    /// Nuovo blocco dopo quello che si sta scrivendo, o in fondo.
    func append(_ text: String = "", caret: Int = .max) {
        guard isEditable else { return }
        // Un blocco vuoto già aperto si riusa.
        if let i = math.index(editing), blocks[i].isBlank {
            let id = blocks[i].id
            edit("testo-\(id)") { $0.blocks[i].text = text }
            textView?.show(text, caret: caret)
            return
        }
        let block = MathPage.Block(text), at = math.index(editing).map { $0 + 1 } ?? blocks.count
        edit { $0.blocks.insert(block, at: at) }
        self.caret = caret
        editing = block.id
    }

    /// Il testo scritto. Una riga vuota comincia un altro blocco, e il cursore lo segue.
    func write(_ text: String, in id: UUID, caret: Int) {
        guard let i = math.index(id) else { return }
        let pieces = MathPage.split(text)
        guard pieces.count > 1 else { edit("testo-\(id)") { $0.blocks[i].text = text }; return }
        var made = pieces.map { MathPage.Block($0.text) }
        made[0].id = id
        let target = pieces.lastIndex { $0.range.location <= caret } ?? 0
        edit { $0.blocks.replaceSubrange(i...i, with: made.enumerated().filter { $0.offset == 0 || $0.offset == target || !$0.element.isBlank }.map(\.element)) }
        if target == 0 { textView?.show(made[0].text, caret: caret) } else {
            self.caret = min(caret, NSMaxRange(pieces[target].range)) - pieces[target].range.location
            editing = made[target].id
        }
        // Il primo pezzo può essere rimasto vuoto.
        edit(undoable: false) { $0.blocks.removeAll { $0.id == id && $0.isBlank && id != editing } }
    }

    /// ⌫ all'inizio di un blocco: si unisce al precedente.
    func mergeBack(_ id: UUID) {
        guard let i = math.index(id), i > 0 else { return }
        let text = blocks[i].text, previous = blocks[i - 1]
        guard previous.graph == nil else { if text.isEmpty { move(from: id, by: -1) }; return }
        edit { $0.blocks[i - 1].text += text; $0.blocks.remove(at: i) }
        caret = previous.text.utf16.count
        editing = previous.id
    }

    /// Le frecce passano al blocco di testo vicino.
    func move(from id: UUID, by step: Int) {
        guard let i = math.index(id) else { return }
        let next = step < 0 ? blocks[..<i].last { $0.graph == nil } : blocks[(i + 1)...].first { $0.graph == nil }
        if let next { begin(next.id, caret: step < 0 ? .max : 0) }
    }

    /// Inserisce un simbolo dove si sta scrivendo. Fuori da una formula ne apre una.
    func insert(_ symbol: MathSymbol) {
        guard isEditable else { return }
        if let textView, editing != nil { textView.insert(symbol) }
        else {
            let text = symbol.isBlock ? symbol.text : "$ \(symbol.text) $", at = (text as NSString).range(of: MathSymbol.cursor)
            append(text.replacingOccurrences(of: MathSymbol.cursor, with: ""), caret: at.location == NSNotFound ? text.utf16.count - (symbol.isBlock ? 0 : 2) : at.location)
        }
    }

    func addFormula() { append("$  $", caret: 2) }

    // MARK: Grafici

    /// Con il cursore in una formula come `$ f(x) = x^2 $`, il grafico parte da quella.
    func addGraph() {
        guard isEditable else { return }
        var graph = GraphDocument()
        let at = math.index(editing).map { $0 + 1 } ?? blocks.count
        if let i = math.index(editing) {
            let inner = blocks[i].text.trimmingCharacters(in: CharacterSet(charactersIn: "$ \n"))
            if let s = try? GraphParser.parse(inner) {
                switch s { case .constant, .value: break; default: graph.add(inner) }
            }
        }
        let block = MathPage.Block(graph: graph)
        edit { $0.blocks.insert(block, at: at) }
        endEditing()
        if graph.items.isEmpty { newGraph = block.id }
    }

    func editGraph(_ id: UUID, _ key: String? = nil, undoable: Bool = true, _ work: (inout GraphDocument) -> Void) {
        edit(key.map { "grafico-\(id)-\($0)" }, undoable: undoable) { page in
            guard let i = page.index(id), var graph = page.blocks[i].graph else { return }
            work(&graph)
            page.blocks[i].graph = graph
        }
    }

    // MARK: Blocchi

    func remove(_ id: UUID) {
        if editing == id { editing = nil }
        edit { $0.blocks.removeAll { $0.id == id } }
    }

    func duplicate(_ id: UUID) {
        guard let i = math.index(id) else { return }
        var copy = blocks[i]
        copy.id = UUID()
        edit { $0.blocks.insert(copy, at: i + 1) }
    }

    func shift(_ id: UUID, by step: Int) {
        guard let i = math.index(id), blocks.indices.contains(i + step) else { return }
        edit { $0.blocks.swapAt(i, i + step) }
    }
}
