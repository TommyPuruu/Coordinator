import SwiftUI
import XCTest
@testable import Coordinator

@MainActor
final class LinkTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() async throws { Library.flush(); try? FileManager.default.removeItem(at: root) }

    private func note(_ lib: Library, _ title: String, _ body: [Run] = []) -> UUID {
        lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, title), Paragraph(block: Block(kind: .body), runs: body)]))
    }

    func testAddresses() {
        let file = UUID(), card = UUID()
        XCTAssertEqual(Link.target(Link.address(file))?.file, file)
        XCTAssertEqual(Link.target(Link.address(file, card: card))?.card, card)
        XCTAssertNil(Link.target("https://example.com/\(file)"))
        XCTAssertNil(Link.target("coordinator://file/niente"))
        let mail = Link.mail("<abc+1/2@mail.example.com>", subject: "Ciao")
        XCTAssertEqual(mail.url, "message:%3Cabc%2B1%2F2%40mail.example.com%3E")
        XCTAssertNotNil(URL(string: mail.url))
        XCTAssertTrue(mail.isMail)
        XCTAssertFalse(Link.isChip("https://example.com"))
    }

    /// L'etichetta nel testo si salva come titolo e indirizzo, e si rilegge uguale.
    func testChipInNote() throws {
        let lib = Library(root: root), target = note(lib, "Analisi"), id = note(lib, "Prova", [Run(text: "vedi ")])
        let editor = EditorController(noteID: id, library: lib, scale: 1), view = editor.view
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertLink(Link(lib.note(target)!))
        let expected = [Run(text: "vedi "), Run(text: "Analisi", link: Link.address(target)), Run(text: " ")]
        XCTAssertEqual(view.document.paragraphs[1].runs, expected)
        // Resta anche dopo aver scritto accanto e cambiato stile e grandezza.
        view.insertText("ok", replacementRange: view.selectedRange())
        view.setScale(1.4)
        view.setSelectedRange(NSRange(location: 6, length: (view.string as NSString).length - 6))
        editor.toggle(\.bold)
        XCTAssertEqual(view.document.paragraphs[1].runs.first { $0.link != nil }?.link, Link.address(target))
        editor.save()
        let again = Library(root: root)
        XCTAssertEqual(again.note(id)?.document.linkedFiles, [target])
        let second = EditorController(noteID: id, library: again, scale: 1)
        XCTAssertEqual(second.view.document, again.note(id)?.document)
        // Copiato come testo diventa il titolo.
        let board = NSPasteboard(name: .init("prova-\(UUID())"))
        board.declareTypes([.string], owner: nil)
        second.view.setSelectedRange(NSRange(location: 6, length: (second.view.string as NSString).length - 6))
        XCTAssertTrue(second.view.writeSelection(to: board, type: .string))
        XCTAssertEqual(board.string(forType: .string), "vedi Analisi ok")
        view.undo(nil)
        board.releaseGlobally()
    }

    func testTypingOpensPicker() {
        let lib = Library(root: root), target = note(lib, "Analisi"), id = note(lib, "Prova")
        let editor = EditorController(noteID: id, library: lib, scale: 1), view = editor.view
        var asked = 0
        view.chooseLink = { _ in asked += 1 }
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        for c in ["a", " ", ">", ">"] { view.insertText(c, replacementRange: view.selectedRange()) }
        XCTAssertEqual(asked, 1)
        view.insertLink(Link(lib.note(target)!))
        XCTAssertEqual(view.document.paragraphs[1].runs.map(\.text), ["a ", "Analisi", " "], "i segni >> spariscono")
    }

    /// Trascinare una nota dall'elenco nel testo la collega; un codice qualunque resta testo.
    func testDrop() {
        let lib = Library(root: root), target = note(lib, "Analisi"), id = note(lib, "Prova")
        let view = EditorController(noteID: id, library: lib, scale: 1).view, board = NSPasteboard(name: .init("prova-\(UUID())"))
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        board.clearContents(); board.setString(target.uuidString, forType: .string)
        XCTAssertTrue(view.readSelection(from: board, type: .string))
        XCTAssertEqual(view.document.linkedFiles, [target])
        board.clearContents(); board.setString(UUID().uuidString, forType: .string)
        XCTAssertTrue(view.readSelection(from: board, type: .string))
        XCTAssertEqual(view.document.linkedFiles, [target])
        board.releaseGlobally()
    }

    func testRenamedTitle() {
        let lib = Library(root: root), target = note(lib, "Analisi")
        let link = Link(lib.note(target)!)
        var document = lib.note(target)!.document
        document.paragraphs[0] = Paragraph(.title, "Analisi [2] #1")
        lib.setDocument(document, for: target)
        XCTAssertEqual(ChipLook(link, in: lib).title, "Analisi [2] #1")
        let text = "Vedi \(link.typst) e basta"
        let now = Link.refreshed(typst: text) { lib.note($0)?.displayTitle }
        XCTAssertTrue(now.contains("[Analisi \\[2\\] \\#1]"), now)
        XCTAssertEqual(Link.refreshed(typst: now) { lib.note($0)?.displayTitle }, now)
        XCTAssertEqual(Link.refreshed(typst: text) { _ in nil }, text)
    }

    func testMathLinkComposes() async {
        let link = Link(url: Link.address(UUID()), title: "Strano #$*_`<>@[x]~=/ \"titolo\"")
        let made = await TypstEngine.compose([.init(key: "a", text: link.typst)], TypstSource.Look())
        XCTAssertNil(made.problems["a"])
        XCTAssertEqual(made.pages["a"]?.links.first?.1.absoluteString, link.url)
    }

    func testCard() throws {
        let lib = Library(root: root), target = note(lib, "Analisi")
        var board = Board.standard
        board.cards = [Board.Card("Studiare", state: board.states[0].id, due: BoardController.noon(.now))]
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Lavori")], board: board)), c = BoardController(noteID: id, library: lib)
        let card = c.board.cards[0].id, link = Link(lib.note(target)!)
        c.attach(link, to: card)
        c.attach(link, to: card)
        XCTAssertEqual(c.board.cards[0].links, [link], "lo stesso file una volta sola")
        c.add(link, in: c.board.states[1].id)
        XCTAssertEqual(c.board.cards[1].title, "Analisi")
        c.edit { $0.update(card) { $0.time = 570; $0.review = true; $0.calendar = false } }
        c.save()
        XCTAssertEqual(Library(root: root).note(id)?.document, c.document)
        XCTAssertEqual(c.board.cards[0].clock, "9:30")
        XCTAssertTrue(Markdown.export(c.document).contains("[Analisi](\(link.url))"))
        // Le bacheche salvate prima di questi campi si leggono ancora.
        let old = #"{"id":"\#(UUID())","title":"x","state":"\#(UUID())"}"#
        XCTAssertEqual(try JSONDecoder().decode(Board.Card.self, from: Data(old.utf8)).links, [])
    }

    func testPicker() {
        let lib = Library(root: root), a = note(lib, "Analisi due"), b = note(lib, "Fisica")
        lib.trash([note(lib, "Analisi vecchia")])
        XCTAssertEqual(FilePicker.matches(lib, "ana").map(\.id), [a])
        XCTAssertEqual(FilePicker.matches(lib, "", excluding: [a]).map(\.id), [b])
    }

    private func click(_ window: NSWindow, _ point: NSPoint, _ flags: NSEvent.ModifierFlags = []) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!)
            try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .milliseconds(150))
    }

    /// Clic vero sul collegamento: si apre il file e non la scheda dell'attività.
    func testClickOnCardLink() async throws {
        let lib = Library(root: root), target = note(lib, "Analisi"), nav = Navigator(library: lib)
        var board = Board.standard
        board.cards = [Board.Card("Studiare", state: board.states[0].id)]
        board.cards[0].links = [Link(lib.note(target)!)]
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Lavori")], board: board)), c = BoardController(noteID: id, library: lib)
        nav.selection = [id]
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 220, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CardView(board: c, card: c.board.cards[0]).frame(width: 220, height: 80, alignment: .bottom).environment(nav))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))
        try await click(window, NSPoint(x: 40, y: 19))
        XCTAssertEqual(nav.selection, [target])
        XCTAssertNil(c.selected, "la scheda resta chiusa")
    }

    func testClickOnChip() async throws {
        let lib = Library(root: root), target = note(lib, "Analisi"), id = note(lib, "Prova", [Run(text: "vedi "), Run(text: "x", link: Link.address(target)), Run(text: " fine")])
        let view = EditorController(noteID: id, library: lib, scale: 1).view
        var opened: [(String, Bool)] = []
        view.openLink = { opened.append(($0.url, $1)) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 500, height: 300))
        view.frame = scroll.bounds
        scroll.documentView = view
        window.contentView = scroll
        window.orderFront(nil)
        defer { window.close() }
        let at = (view.string as NSString).range(of: "\u{FFFC}").location
        view.layoutManager!.ensureLayout(for: view.textContainer!)
        let glyph = view.layoutManager!.boundingRect(forGlyphRange: NSRange(location: at, length: 1), in: view.textContainer!)
        let point = view.convert(NSPoint(x: glyph.midX + view.textContainerOrigin.x, y: glyph.midY + view.textContainerOrigin.y), to: nil)
        try await click(window, point)
        try await click(window, point, .command)
        XCTAssertEqual(opened.map(\.0), [Link.address(target), Link.address(target)])
        XCTAssertEqual(opened.map(\.1), [false, true])
    }
}
