import PDFKit
import SwiftUI
import XCTest
@testable import Coordinator

@MainActor
final class MathTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func controller(_ source: String) -> (MathController, Library) {
        let lib = Library(root: root)
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Prova")], math: MathPage(source: source)))
        return (MathController(noteID: id, library: lib), lib)
    }
    private func texts(_ c: MathController) -> [String] { c.blocks.map(\.text) }
    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<250 { if done() { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail("non è successo: \(what)")
    }

    func testSplit() {
        func split(_ s: String) -> [String] { MathPage.split(s, joinLists: true).map(\.text) }
        XCTAssertEqual(split("uno\n\ndue\n \n\ntre"), ["uno", "due", "tre"])
        XCTAssertEqual(split("$ a\n\nb $\n\nx"), ["$ a\n\nb $", "x"], "una formula resta intera")
        XCTAssertEqual(split("```\na\n\nb\n```\n\nx"), ["```\na\n\nb\n```", "x"])
        XCTAssertEqual(split("#let f(x) = {\n  x\n\n  x\n}\n\nx"), ["#let f(x) = {\n  x\n\n  x\n}", "x"])
        XCTAssertEqual(split("- a\n\n- b\n\nx"), ["- a\n\n- b", "x"], "l'elenco resta unito")
        XCTAssertEqual(split("costa 5$\n\naltro"), ["costa 5$", "altro"], "un dollaro solo non inghiotte la pagina")
        XCTAssertEqual(split("#f(\n\naltro"), ["#f(", "altro"], "una parentesi aperta non inghiotte la pagina")
        for (piece, r) in MathPage.split("è 𝛑\n\nb\n\n") { XCTAssertEqual(("è 𝛑\n\nb\n\n" as NSString).substring(with: r), piece) }
    }

    func testComposeIsolatesErrors() async throws {
        let (c, _) = controller("#let k = 7\n\nTesto con $k$\n\n$ parola + 1 $\n\n$ frac(1, 2 $\n\n= Fine")
        c.look.width = 500
        try await wait("composizione") { c.pages.count == 3 && c.problems.count == 2 }
        let keys = c.blocks.map { MathController.key($0.id) }
        XCTAssertTrue(c.pages[keys[0]]!.isEmpty)
        XCTAssertFalse(c.pages[keys[1]]!.isEmpty)
        XCTAssertTrue(c.problems[keys[2]]!.contains("«parola»"), c.problems[keys[2]]!)
        XCTAssertEqual(c.problems[keys[3]], "Manca un segno di chiusura.")
        XCTAssertNil(c.failure)
    }

    func testResults() {
        func results(_ s: String) -> [String] { let p = MathPage(source: s), r = MathSolver.results(p.blocks); return p.blocks.map { r[$0.id] ?? "" } }
        XCTAssertTrue(results("$ 2 + 3 dot 4 = $")[0].contains("\"14\""))
        let r = results("$ a = 3 $\n\n$ f(x) = x^2 $\n\n$ f(a) + 1 = $\n\n$ integral_0^1 x^2 dif x = $\n\n$ b + 1 = $\n\n$ x <= $")
        XCTAssertEqual(r[0], ""); XCTAssertEqual(r[1], "")
        XCTAssertTrue(r[2].contains("\"10\""), r[2])
        XCTAssertTrue(r[3].contains("(1)/3"), r[3])
        XCTAssertEqual(r[4], "", "b non ha un valore"); XCTAssertEqual(r[5], "")
        XCTAssertEqual(TypstSource.answered("$ 1 + 1 = $", "R"), "$ 1 + 1 = R $")
    }

    /// Ogni simbolo del riquadro deve essere valido per Typst.
    func testSymbolsCompile() async {
        let slots = MathSymbol.groups.flatMap { g in g.symbols.map { s in TypstSource.Slot(key: g.name + "/" + s.name, text: (s.isBlock ? s.text : "$ x\(s.text.first?.isLetter == true ? " " : "")\(s.text) $").replacingOccurrences(of: "▮", with: "a")) } }
        let made = await TypstEngine.compose(slots, .init())
        XCTAssertEqual(made.problems, [:]); XCTAssertNil(made.failure)
        XCTAssertTrue(slots.allSatisfy { made.pages[$0.key]?.isEmpty == false })
        XCTAssertEqual(Set(MathSymbol.groups.flatMap(\.symbols).map(\.id)).count, slots.count)
    }

    func testWriting() {
        let (c, lib) = controller("uno\n\ndue")
        let first = c.blocks[0].id, second = c.blocks[1].id
        c.begin(first)
        c.write("uno\n\n", in: first, caret: 5)
        XCTAssertEqual(texts(c), ["uno", "", "due"], "due a capo aprono un blocco")
        XCTAssertEqual(c.editing, c.blocks[1].id)
        c.endEditing()
        XCTAssertEqual(texts(c), ["uno", "due"], "un blocco vuoto sparisce")
        c.begin(second)
        c.mergeBack(second)
        XCTAssertEqual(texts(c), ["unodue"]); XCTAssertEqual(c.caret, 3); XCTAssertEqual(c.editing, first)
        c.undo()
        XCTAssertEqual(texts(c), ["uno", "due"])
        c.begin(first)
        c.write("a\n\nb\n\nc", in: first, caret: 7)
        XCTAssertEqual(texts(c), ["a", "b", "c", "due"], "un testo incollato si divide")
        XCTAssertEqual(c.editing, c.blocks[2].id)
        c.finish()
        XCTAssertEqual(lib.note(c.noteID)?.document.math?.source, "a\n\nb\n\nc\n\ndue")
    }

    func testCaretStartsInsideFormula() {
        let (c, _) = controller("$ x^2 $\n\ntesto")
        c.begin(c.blocks[0].id); XCTAssertEqual(c.caret, 5)
        c.begin(c.blocks[1].id); XCTAssertEqual(c.caret, .max)
        c.move(from: c.blocks[1].id, by: -1); XCTAssertEqual(c.caret, 5)
    }

    func testTextView() async throws {
        let (c, _) = controller("")
        c.append()
        let view = MathTextView.make(c, try XCTUnwrap(c.editing))
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        try await wait("cursore") { window.firstResponder === view }
        func type(_ s: String) { for ch in s { view.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        type("$")
        XCTAssertEqual(view.string, "$  $"); XCTAssertEqual(view.selectedRange().location, 2)
        type("sqrt(x)")
        XCTAssertEqual(view.string, "$ sqrt(x) $", "la parentesi di chiusura non si raddoppia")
        type("$")
        XCTAssertEqual(view.string, "$ sqrt(x) $"); XCTAssertEqual(view.selectedRange().location, 11)
        type(" e $")
        XCTAssertEqual(view.string, "$ sqrt(x) $ e $$")
        c.insert(MathSymbol("", "sqrt(▮)", ""))
        XCTAssertEqual(view.string, "$ sqrt(x) $ e $sqrt()$"); XCTAssertEqual(view.selectedRange().location, 20)
        XCTAssertEqual(c.blocks[0].text, view.string)
        view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(view.selectedRange().location, 21)
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertNil(c.editing)
        window.close()
    }

    func testGraph() throws {
        let (c, _) = controller("$ f(x) = x^2 $")
        c.begin(c.blocks[0].id)
        c.addGraph()
        let id = c.blocks[1].id
        XCTAssertEqual(c.blocks[1].graph?.text, "f(x) = x^2"); XCTAssertNil(c.editing)
        c.editGraph(id) { $0.add("a x + b") }
        XCTAssertEqual(c.blocks[1].graph?.items.map(\.text), ["f(x) = x^2", "a x + b", "a = 1", "b = 1"])
        XCTAssertEqual(c.blocks[1].graph?.items[2].slider?.value, 1)
        let undone = c.document
        c.editGraph(id, undoable: false) { $0.window.x = 4; $0.moved = true }
        XCTAssertNotEqual(c.document, undone)
        c.undo()
        XCTAssertEqual(c.blocks[1].graph?.items.count, 1, "spostarsi nel grafico non è un passo da annullare")
        let data = try JSONEncoder().encode(c.document)
        XCTAssertEqual(try JSONDecoder().decode(NoteDocument.self, from: data), c.document)
        XCTAssertEqual(MathPage(source: c.math.source).blocks.map(\.source), c.math.blocks.map(\.source))
    }

    func testFileAndSearch() {
        let (c, lib) = controller("Serie di *Taylor*\n\n$ e^x $\n\n```grafico\ny = x\n```")
        let note = lib.note(c.noteID)!
        XCTAssertEqual(note.document.titleAndSnippet.1, "Serie di Taylor")
        XCTAssertTrue(note.document.plainText.contains("e^x"))
        XCTAssertTrue(SearchToken.math.matches(note)); XCTAssertFalse(SearchToken.boards.matches(note))
        let back = TypstSource.parse(Export.source(note.document), name: "file")
        XCTAssertEqual(back.paragraphs.first?.text, "Prova"); XCTAssertEqual(back.math?.source, note.document.math?.source)
        XCTAssertEqual(NoteDocument(math: MathPage()).kind, .math); XCTAssertTrue(NoteDocument(math: MathPage()).isBlank)
    }

    func testPDF() async throws {
        let (c, _) = controller("= Capitolo\n\n$ 2 + 3 = $\n\n$ parola $\n\n```grafico\nsin x\nx = 1\n```")
        let made = await MathPDF.make(c.document)
        XCTAssertEqual(made.problem, "Un blocco contiene un errore e non è nel PDF.")
        let text = try XCTUnwrap(PDFDocument(data: XCTUnwrap(made.data))?.string)
        XCTAssertNotNil(PDFDocument(data: made.data!)?.printOperation(for: NSPrintInfo.shared.copy() as? NSPrintInfo, scalingMode: .pageScaleToFit, autoRotate: true))
        XCTAssertTrue(text.contains("Prova") && text.contains("Capitolo"), text)
        if let out = ProcessInfo.processInfo.environment["COORDINATOR_SNAPSHOTS"] { try made.data?.write(to: URL(filePath: out + "/pagina.pdf")) }
    }

    func testDraw() async throws {
        guard let out = ProcessInfo.processInfo.environment["COORDINATOR_SNAPSHOTS"] else { throw XCTSkip("solo su richiesta") }
        let (c, lib) = controller(Self.sample)
        let nav = Navigator(library: lib)
        let note = lib.note(c.noteID)!
        for dark in [true, false] {
            for (name, view) in [("pagina", AnyView(MathPane(note: note))), ("simboli", AnyView(SymbolPalette(page: c)))] {
                let size = name == "pagina" ? CGSize(width: 760, height: 1500) : CGSize(width: 304, height: 620)
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.theme, .cyan).tint(Theme.cyan.color).environment(nav).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderBack(nil)
                if name == "pagina" { try await Task.sleep(for: .milliseconds(1200)); nav.math?.begin(nav.math!.blocks[2].id) }
                try await Task.sleep(for: .milliseconds(1200))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(out)/mat-\(name)-\(dark ? "scuro" : "chiaro").png"))
                window.close()
            }
        }
    }

    static let sample = """
    = Studio di funzione

    #definizione("derivata")[Il limite del rapporto incrementale, se esiste ed è *finito*.]

    $ f'(x) = lim_(h -> 0) (f(x + h) - f(x))/h $

    La funzione $f(x) = x^3 - 3x$ è dispari, quindi basta studiarla per $x >= 0$.

    $ integral_0^1 x^2 dif x = $

    + Dominio: $RR$
    + Zeri: $0$ e $plus.minus sqrt(3)$

    #let k = 2

    $ parola + 1 $

    ```grafico
    f(x) = x^3 - 3x
    a x + 1
    a = 0.5
    integral_0^1 x^2 dif x
    ```
    """
}
