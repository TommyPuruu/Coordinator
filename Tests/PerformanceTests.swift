import SwiftUI
import XCTest
@testable import Coordinator

/// Tempi delle operazioni frequenti con un archivio grande. Solo su richiesta: TEST_RUNNER_COORDINATOR_PERF=1.
@MainActor
final class PerformanceTests: XCTestCase {
    private var report: [String] = []

    private func time(_ name: String, _ times: Int = 1, _ work: () -> Void) {
        let clock = ContinuousClock(), took = clock.measure { for _ in 0..<times { work() } }
        report.append(String(format: "PERF %@: %.3f ms", name, Double(took.components.attoseconds) / 1e15 / Double(times) + Double(took.components.seconds) * 1000 / Double(times)))
    }

    static func long(_ count: Int) -> NoteDocument {
        var out = [Paragraph(.title, "Nota lunga")]
        for i in 0..<count {
            switch i % 10 {
            case 0: out.append(Paragraph(.heading, "Sezione \(i)"))
            case 1, 2: out.append(Paragraph(.check, "Attività \(i) da finire #lavoro"))
            case 3, 4: out.append(Paragraph(.number, "Voce numerata \(i)"))
            case 5: var p = Paragraph(.mono, "let x = \(i) // commento"); p.block.language = "swift"; out.append(p)
            default: out.append(Paragraph(.body, "Un paragrafo di testo abbastanza lungo da occupare più di una riga nella finestra, con qualche parola in più per la prova numero \(i)."))
            }
        }
        out.append(Paragraph(.body, "fine"))
        return NoteDocument(paragraphs: out)
    }

    func testLargeLibrary() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["COORDINATOR_PERF"] != nil, "Solo su richiesta.")
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); print(report.joined(separator: "\n")) }
        let made = Library(root: root)
        let folders = (0..<10).map { made.addFolder("Cartella \($0)") }
        made.addFolder("Smart", rule: SmartRule([SmartFilter(.tags, .anySelected, tags: ["lavoro"])]))
        let words = NoteDocument(paragraphs: Self.long(40).paragraphs)
        for i in 0..<1500 { made.addNote(in: folders[i % 10], document: NoteDocument(paragraphs: [Paragraph(.title, "Nota \(i) #tag\(i % 30)")] + words.paragraphs.dropFirst())) }

        Library.flush()
        time("apertura archivio, 1500 note", 3) { _ = Library(root: root) }
        let lib = Library(root: root), nav = Navigator(library: lib)
        time("elenco", 20) { _ = nav.groups }
        time("tag", 20) { _ = nav.tags }
        time("conteggi della barra laterale", 10) { for f in lib.folders { _ = nav.count(.folder(f.id)) } }
        time("cerca") { nav.search = "prova numero 38"; _ = nav.groups }
        time("cerca, lettera successiva") { nav.search = "prova numero 38."; _ = nav.groups }
        nav.search = ""
        var n = 0
        let id = lib.notes[700].id
        time("salva e aggiorna elenco", 20) {
            n += 1
            var d = lib.note(id)!.document
            d.paragraphs[2].runs[0].text += "\(n)"
            lib.setDocument(d, for: id)
            _ = nav.groups; _ = nav.tags
            for f in lib.folders { _ = nav.count(.folder(f.id)) }
        }

        let long = lib.addNote(document: Self.long(800))
        let editor = EditorController(noteID: long, library: lib, scale: 1), view = editor.view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 700))
        scroll.documentView = view
        window.contentView = scroll
        view.layoutManager!.ensureLayout(for: view.textContainer!)
        func draw() { let r = scroll.documentVisibleRect; let rep = view.bitmapImageRepForCachingDisplay(in: r)!; view.cacheDisplay(in: r, to: rep) }
        for (name, at) in [("all'inizio", 30), ("in fondo", view.string.utf16.count)] {
            view.setSelectedRange(NSRange(location: at, length: 0))
            view.scrollRangeToVisible(view.selectedRange())
            time("tasto in nota lunga \(name)", 60) { view.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0)) }
            time("disegno nota lunga \(name)", 30, draw)
        }
        time("documento della nota lunga", 20) { _ = view.document }
        time("esporta nota lunga", 10) { _ = Markdown.export(view.document) }
        time("salva nota lunga", 10) { view.insertText("b", replacementRange: NSRange(location: NSNotFound, length: 0)); editor.save() }
        editor.save()
        time("apertura nota lunga", 5) { _ = EditorController(noteID: long, library: lib, scale: 1) }

        let graph = GraphDocument(items: [GraphItem("f(x) = a x^2 + b"), GraphItem("a = 1"), GraphItem("b = 2")])
        let page = MathPage(blocks: (0..<20).map { MathPage.Block("$ x_\($0) = integral_0^1 e^(-t^2) dif t $") } + [MathPage.Block(graph: graph)])
        let mathID = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "M")], math: page))
        let math = MathController(noteID: mathID, library: lib)
        math.look = TypstSource.Look(width: 500, size: 13, text: "#000000", accent: "#0000ff")
        while !math.isReady { try await Task.sleep(for: .milliseconds(5)) }
        let block = page.blocks[0].id, before = TypstEngine.runs
        var usage = rusage(), after = rusage()
        getrusage(RUSAGE_CHILDREN, &usage)
        for i in 0..<60 { math.write("$ x + \(i) $", in: block, caret: 3); try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(400))
        getrusage(RUSAGE_CHILDREN, &after)
        func ms(_ r: rusage) -> Double { Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1000 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1000 }
        report.append("PERF 60 tasti nella pagina matematica: \(TypstEngine.runs - before) avvii di Typst, \(ms(after) - ms(usage)) ms di CPU")
    }

    /// CPU usata dall'interfaccia vera: passare da una nota all'altra, scrivere, restare fermi.
    func testInterface() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["COORDINATOR_PERF"] != nil, "Solo su richiesta.")
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), lib = Library(root: root)
        defer { try? FileManager.default.removeItem(at: root); print(report.joined(separator: "\n")) }
        for i in 0..<600 { lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Nota \(i) #tag\(i % 30)")] + Self.long(20).paragraphs.dropFirst())) }
        let nav = Navigator(library: lib), host = NSHostingController(rootView: MainView().themed().environment(nav))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .resizable, .closable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.setFrame(NSRect(x: 60, y: 60, width: 1120, height: 720), display: true)
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(1500))
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1000 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1000 }
        // Con COORDINATOR_PERF uguale al nome di una prova si ripete solo quella, per esaminarla con `sample`.
        let only = ProcessInfo.processInfo.environment["COORDINATOR_PERF"]!
        func measure(_ name: String, _ times: Int, _ work: (Int) -> Void) async throws {
            if only != "1" { guard only == name else { return } }
            let times = only == "1" ? times : 60
            let start = cpu()
            var worst = 0.0
            for i in 0..<times {
                let one = cpu()
                work(i)
                try await Task.sleep(for: .milliseconds(120))
                worst = max(worst, cpu() - one)
            }
            report.append(String(format: "PERF interfaccia, %@: %.1f ms di CPU (massimo %.1f)", name, (cpu() - start) / Double(times), worst))
        }
        report.append("PERF pulsanti nella barra: \(window.toolbar?.items.count ?? 0)")
        let ids = nav.groups.flatMap(\.notes).prefix(12).map(\.id)
        try await measure("fermo", 8) { _ in }
        func items() -> [ObjectIdentifier] { (window.toolbar?.items ?? []).map { ObjectIdentifier($0) } }
        let before = items()
        nav.selection = [ids[3]]
        try await Task.sleep(for: .milliseconds(300))
        report.append("PERF pulsanti rifatti cambiando nota: \(zip(before, items()).count { $0 != $1 })  \(window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])")
        try await measure("cambio nota", 24) { nav.selection = [ids[$0 % 12]] }
        try await measure("fermo", 8) { _ in }
        try await measure("tasto", 24) { _ in nav.editor?.view.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        try await measure("salvataggio", 8) { _ in nav.editor?.view.insertText("b", replacementRange: NSRange(location: NSNotFound, length: 0)); nav.editor?.save() }
        window.close()
    }
}
