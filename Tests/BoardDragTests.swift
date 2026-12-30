import SwiftUI
import XCTest
@testable import Coordinator

/// Apre la finestra vera con una bacheca e trascina attività e colonne tra le posizioni in cui sono disegnate.
@MainActor
final class BoardDragTests: XCTestCase {
    private var window: NSWindow!
    private var board: BoardController!

    override func tearDown() async throws { window?.close(); window = nil }

    private func open() async throws {
        let lib = Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        var b = Board.standard
        for (i, column) in [["a", "b"], ["c"], ["d", "e"]].enumerated() { b.cards += column.map { Board.Card($0, state: b.states[i].id) } }
        b.states.append(Board.Label("Altro", .brown, .doing))
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Prova")], board: b))
        let nav = Navigator(library: lib)
        nav.selection = [id]
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1120, height: 720), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView().environment(nav).environment(\.theme, .purple))
        window.setContentSize(CGSize(width: 1120, height: 720))
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(800))
        board = try XCTUnwrap(nav.board)
    }

    private func snap(_ name: String) throws {
        guard let out = ProcessInfo.processInfo.environment["COORDINATOR_SNAPSHOTS"] else { return }
        let view = window.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }

    private func center(_ frame: CGRect?, dx: CGFloat = 0, dy: CGFloat = 0) throws -> CGPoint {
        let f = try XCTUnwrap(frame)
        return CGPoint(x: f.midX + dx, y: f.midY + dy)
    }
    private func card(_ title: String) -> CGRect? { board.board.cards.first { $0.title == title }.flatMap { board.drag.cards[$0.id] } }
    private func column(_ i: Int) -> CGRect? { board.drag.columns[board.board.states[i].id] }
    private func item(_ title: String) -> BoardDrag.Item { .card(board.board.cards.first { $0.title == title }!.id) }
    private var names: [[String]] { board.board.states.map { board.cards(in: $0.id).map(\.title) } }

    private func drag(_ item: BoardDrag.Item, _ frame: CGRect?, to b: CGPoint, release: Bool = true) async throws {
        let frame = try XCTUnwrap(frame), a = CGPoint(x: frame.minX + 30, y: frame.minY + 10)
        for i in 1...4 {
            board.drag.move(item, frame: frame, start: a, to: CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 4, y: a.y + (b.y - a.y) * CGFloat(i) / 4), in: board)
            try await Task.sleep(for: .milliseconds(10))
        }
        guard release else { return }
        board.drag.end(in: board)
        XCTAssertNil(board.drag.item, "al rilascio non resta nulla")
        try await Task.sleep(for: .milliseconds(120))
    }
    private func drag(_ title: String, to b: CGPoint, release: Bool = true) async throws { try await drag(item(title), card(title), to: b, release: release) }
    private func drag(column i: Int, to b: CGPoint) async throws { try await drag(.state(board.board.states[i].id), column(i), to: b) }

    func testDragCards() async throws {
        try await open()
        XCTAssertEqual(names, [["a", "b"], ["c"], ["d", "e"], []])
        try await drag("b", to: center(card("c"), dy: -20))
        XCTAssertEqual(names, [["a"], ["b", "c"], ["d", "e"], []])
        // Nella prima colonna, e poi di nuovo fuori, anche quando resta vuota.
        try await drag("d", to: center(card("a"), dy: 60))
        XCTAssertEqual(names, [["a", "d"], ["b", "c"], ["e"], []])
        try await drag("a", to: center(card("d"), dy: 60))
        XCTAssertEqual(names[0], ["d", "a"])
        for title in ["d", "a"] { try await drag(title, to: center(card("e"), dy: 80)) }
        XCTAssertEqual(names, [[], ["b", "c"], ["e", "d", "a"], []])
        try await drag("c", to: center(column(0)))
        XCTAssertEqual(names[0], ["c"])
        // Lasciata fuori dalla bacheca non si sposta.
        let before = names
        try await drag("c", to: CGPoint(x: -100, y: 300))
        XCTAssertEqual(names, before)
    }

    func testDragColumns() async throws {
        try await open()
        func order() -> [String] { board.board.states.map(\.name) }
        try await drag(column: 0, to: center(column(1), dx: 30))
        XCTAssertEqual(order(), ["In corso", "Da fare", "Fatto", "Altro"])
        // La nuova prima colonna deve funzionare come le altre, più volte di seguito.
        for _ in 0..<3 {
            let first = order()[0]
            try await drag(column: 0, to: center(column(1), dx: 30))
            XCTAssertEqual(order()[1], first)
            try await drag(column: 1, to: center(column(0), dx: -30))
            XCTAssertEqual(order()[0], first)
        }
        let title = names[0][0]
        try await drag(title, to: center(card("d"), dy: -20))
        XCTAssertEqual(names[2].first, title)
    }

    /// Il nome in modifica deve avere il cursore: senza, il campo resta aperto e la colonna non si trascina più.
    func testRename() async throws {
        try await open()
        for i in [0, 1, 0] {
            board.renaming = board.board.states[i].id
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual((window.firstResponder as? NSTextView)?.string, board.board.states[i].name, "il cursore è nel nome della colonna")
            window.makeFirstResponder(nil)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertNil(board.renaming, "uscendo dal campo la rinomina finisce")
            board.renaming = nil
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func testCancel() async throws {
        try await open()
        let start = board.document
        try await drag("a", to: center(card("c")), release: false)
        XCTAssertNotNil(board.drag.target)
        try snap("trascina")
        board.drag.cancel()
        try await drag("a", to: center(card("d")), release: false)
        XCTAssertNil(board.drag.item, "dopo Esc il movimento non riprende")
        board.drag.end(in: board)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(board.document, start)
        try await drag("a", to: center(card("c"), dy: 40))
        XCTAssertEqual(names[1], ["c", "a"], "il trascinamento seguente funziona")
    }

    func testAutoscroll() async throws {
        try await open()
        board.edit { b in b.states += [Board.Label("Sei", .red, .todo), Board.Label("Sette", .red, .todo)] }
        try await Task.sleep(for: .milliseconds(300))
        let last = board.board.states.last!.id
        XCTAssertGreaterThan(try XCTUnwrap(board.drag.columns[last]).minX, board.drag.area.width, "l'ultima colonna è nascosta")
        try await drag("a", to: CGPoint(x: board.drag.area.width - 6, y: 150), release: false)
        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertLessThan(try XCTUnwrap(board.drag.columns[last]).maxX, board.drag.area.width)
        board.drag.end(in: board)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(names.last, ["a"])
    }

    func testCalendar() async throws {
        try await open()
        let day = BoardController.noon(.now)
        board.edit { $0.cards[0].due = day }
        board.options.layout = .calendar
        defer { UserDefaults.standard.removeObject(forKey: BoardController.key(board.noteID)) }
        try await Task.sleep(for: .milliseconds(400))
        let other = try XCTUnwrap(board.drag.days.keys.sorted().first { !Calendar.current.isDate($0, inSameDayAs: day) })
        let cell = try XCTUnwrap(board.drag.days[Calendar.current.startOfDay(for: day)])
        try await drag(.card(board.board.cards[0].id), cell, to: center(board.drag.days[other]))
        XCTAssertEqual(board.board.cards[0].due, BoardController.noon(other))
    }
}
