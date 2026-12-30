import SwiftUI
import XCTest
@testable import Coordinator

@MainActor
final class BoardTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func controller(_ titles: [[String]] = [["a", "b", "c"], ["d"], []]) -> (BoardController, Library) {
        let lib = Library(root: root)
        var board = Board.standard
        for (i, column) in titles.enumerated() { board.cards += column.map { Board.Card($0, state: board.states[i].id) } }
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Lavori")], board: board))
        return (BoardController(noteID: id, library: lib), lib)
    }
    private func names(_ c: BoardController) -> [[String]] { c.board.states.map { c.cards(in: $0.id).map(\.title) } }
    private func id(_ c: BoardController, _ title: String) -> UUID { c.board.cards.first { $0.title == title }!.id }

    func testMoveAndUndo() {
        let (c, lib) = controller()
        let s = c.board.states.map(\.id), start = c.document
        c.place(id(c, "c"), in: s[0], before: id(c, "a"))
        XCTAssertEqual(names(c), [["c", "a", "b"], ["d"], []])
        c.place(id(c, "a"), in: s[1], before: id(c, "d"))
        XCTAssertEqual(names(c), [["c", "b"], ["a", "d"], []])
        c.place(id(c, "a"), in: s[2], before: nil)
        XCTAssertEqual(names(c), [["c", "b"], ["d"], ["a"]])
        c.shift(id(c, "c"), by: 1)
        XCTAssertEqual(names(c)[0], ["b", "c"])
        c.shift(id(c, "c"), by: 1)
        c.shift(id(c, "c"), by: -1)
        XCTAssertEqual(names(c)[0], ["c", "b"])
        c.shiftState(id(c, "a"), by: 1)
        XCTAssertEqual(names(c)[2], ["a"], "oltre l'ultimo stato non si va")
        c.save()
        XCTAssertEqual(Library(root: lib.root).note(c.noteID)?.document, c.document)
        while c.canUndo { c.undo() }
        XCTAssertEqual(c.document, start)
        c.redo()
        XCTAssertEqual(names(c)[0], ["c", "a", "b"])
        // Lasciarla dov'è già non crea un passo da annullare.
        let before = c.document
        c.place(id(c, "b"), in: s[0], before: nil)
        XCTAssertEqual(c.document, before)
    }

    func testDraft() {
        let (c, lib) = controller()
        let s = c.board.states.map(\.id)
        c.startDraft(in: s[1])
        c.draft?.text = "  nuova "
        c.commitDraft(again: true)
        XCTAssertEqual(names(c)[1], ["d", "nuova"])
        XCTAssertEqual(c.draft?.text, "")
        let steps = c.document
        c.commitDraft(again: true)
        XCTAssertNil(c.draft)
        XCTAssertEqual(c.document, steps, "una bozza vuota non lascia traccia")
        // Cambiando nota con un'attività scritta a metà, il testo non va perso.
        c.startDraft(in: s[0]); c.draft?.text = "a metà"
        c.finish()
        XCTAssertTrue(lib.note(c.noteID)!.document.board!.cards.contains { $0.title == "a metà" })
    }

    func testTypingIsOneStep() {
        let (c, _) = controller()
        for text in ["L", "La", "Lav"] { c.title = text }
        c.details = "prima\nseconda #casa"
        XCTAssertEqual(c.document.tags, ["casa"])
        XCTAssertEqual(c.document.paragraphs.map(\.text), ["Lav", "prima", "seconda #casa"])
        c.undo(); XCTAssertEqual(c.details, "")
        c.undo(); XCTAssertEqual(c.title, "Lavori")
    }

    func testTagsAndGroups() {
        let (c, _) = controller()
        let a = id(c, "a"), priority = c.board.groups[0], type = c.board.groups[1], people = c.board.groups[2]
        c.edit { $0.toggle(priority.tags[0].id, on: a); $0.toggle(priority.tags[1].id, on: a) }
        XCTAssertEqual(c.board.labels(c.board.card(a)!).map(\.name), ["Media"], "scelta singola")
        c.edit { $0.toggle(type.tags[1].id, on: a); $0.toggle(type.tags[0].id, on: a) }
        XCTAssertEqual(c.board.labels(c.board.card(a)!).map(\.name), ["Media", "Lavoro", "Personale"])
        var made: UUID?
        c.edit { made = $0.tag(named: " Anna ", in: people.id) }
        c.edit { XCTAssertEqual($0.tag(named: "anna", in: people.id), made) }
        XCTAssertEqual(c.board.groups[2].tags.map(\.name), ["Anna"])
        c.edit { $0.updateGroup(type.id) { $0.multiple = false } }
        XCTAssertEqual(c.board.labels(c.board.card(a)!, in: type.id).count, 1)
        c.edit { $0.removeGroup(priority.id) }
        XCTAssertFalse(c.board.card(a)!.tags.contains(priority.tags[1].id))
        c.undo()
        XCTAssertTrue(c.board.card(a)!.tags.contains(priority.tags[1].id))
    }

    func testStates() {
        let (c, _) = controller()
        c.addState()
        XCTAssertEqual(c.board.states.map(\.name), ["Da fare", "In corso", "Fatto", "Nuovo stato"])
        XCTAssertEqual(c.renaming, c.board.states[3].id)
        let first = c.board.states[0].id, second = c.board.states[1].id
        c.edit { $0.removeState(first, movingTo: second) }
        XCTAssertEqual(names(c)[0], ["a", "b", "c", "d"], "le attività restano")
        c.undo()
        XCTAssertEqual(names(c)[0], ["a", "b", "c"])
        c.edit { b in b.states.map(\.id).forEach { b.removeState($0, movingTo: first) } }
        XCTAssertEqual(c.board.states.count, 1)
        c.edit { $0.removeState(first, movingTo: first) }
        XCTAssertEqual(c.board.states.count, 1, "l'ultimo stato non si elimina")
    }

    func testDragStates() {
        let (c, _) = controller()
        let s = c.board.states.map(\.id), start = c.document
        func order() -> [String] { c.board.states.map(\.name) }
        c.place(column: s[0], beside: s[2], after: true)
        XCTAssertEqual(order(), ["In corso", "Fatto", "Da fare"])
        c.place(column: s[0], beside: s[1], after: false)
        XCTAssertEqual(order(), ["Da fare", "In corso", "Fatto"])
        c.place(column: s[2], beside: s[0], after: true)
        XCTAssertEqual(order(), ["Da fare", "Fatto", "In corso"])
        XCTAssertEqual(c.cards(in: s[0]).count, 3, "le attività seguono la colonna")
        let before = c.document
        c.place(column: s[2], beside: s[2], after: true)
        c.place(column: s[2], beside: s[0], after: true)
        XCTAssertEqual(c.document, before, "lasciarla dov'è non cambia nulla")
        while c.canUndo { c.undo() }
        XCTAssertEqual(c.document, start)
    }

    func testStateIcon() throws {
        let (c, _) = controller()
        let id = c.board.states[1].id
        c.edit { $0.updateState(id) { $0.icon = NoteIcon.hourglass.rawValue } }
        XCTAssertEqual(c.board.states[1].symbol, "hourglass")
        XCTAssertEqual(c.board.states[1].step, .doing, "l'icona non cambia il significato dello stato")
        c.edit { $0.updateState(id) { $0.icon = "simbolo.futuro" } }
        XCTAssertEqual(c.board.states[1].symbol, Board.Phase.doing.symbol)
    }

    /// Da macOS 27 un'immagine in un menu resta nascosta se non è richiesta: i colori devono vedersi.
    func testMenusShowColors() throws {
        let menu = NSHostingMenu(rootView: Group { TintMenu(tint: .blue) { _ in }; StateName(state: Board.standard.states[0]); TagName(tag: Board.standard.groups[0].tags[0]) })
        menu.update()
        let colors = try XCTUnwrap(menu.items.first?.submenu)
        colors.delegate?.menuNeedsUpdate?(colors)
        colors.update()
        XCTAssertEqual(colors.items.map(\.title), Board.Tint.allCases.map(\.label))
        for item in colors.items {
            XCTAssertEqual(item.image?.isTemplate, false, item.title)
            if item.responds(to: Selector(("preferredImageVisibility"))) { XCTAssertEqual(item.value(forKey: "preferredImageVisibility") as? Int, 1, item.title) }
        }
    }

    func testFilterSortAndSearch() {
        let (c, _) = controller()
        let high = c.board.groups[0].tags[0].id, low = c.board.groups[0].tags[2].id, day: (Int) -> Date = { BoardController.noon(.now.addingTimeInterval(Double($0) * 86_400)) }
        c.edit { b in
            b.toggle(low, on: b.cards[0].id); b.toggle(high, on: b.cards[2].id)
            b.cards[0].due = day(3); b.cards[1].due = day(-2)
            b.cards[3].state = b.states[2].id; b.cards[3].due = day(-2); b.cards[2].notes = "chiamare Marta"
        }
        XCTAssertTrue(c.board.isOverdue(c.board.cards[1]))
        XCTAssertFalse(c.board.isOverdue(c.board.cards[3]), "completata")
        c.options.sort = .due; XCTAssertEqual(names(c)[0], ["b", "a", "c"])
        c.options.sort = .group(c.board.groups[0].id); XCTAssertEqual(names(c)[0], ["c", "a", "b"])
        let same = c.document
        c.place(id(c, "a"), in: c.board.states[0].id, before: id(c, "c"))
        XCTAssertEqual(c.document, same, "con un ordinamento attivo la posizione non cambia")
        c.options.sort = .manual
        c.options.filter = [high]; XCTAssertEqual(c.cards.map(\.title), ["c"])
        c.options.filter = []; c.options.hideDone = true; XCTAssertEqual(c.cards.count, 3)
        c.search = "marta"; XCTAssertEqual(c.cards.map(\.title), ["c"])
        // La vista scelta resta, senza modificare la nota.
        XCTAssertTrue(BoardController(noteID: c.noteID, library: Library(root: root)).options.hideDone)
        UserDefaults.standard.removeObject(forKey: BoardController.key(c.noteID))
    }

    func testLibrary() throws {
        let (c, lib) = controller()
        XCTAssertEqual(lib.note(c.noteID)?.snippet, "3 da fare, 1 in corso")
        lib.createPassword("prova")
        lib.setLocked(true, for: c.noteID)
        let file = root.appending(path: "Notes/\(c.noteID.uuidString).json")
        Library.flush()
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("Da fare"), "su disco è cifrata")
        let again = Library(root: root)
        XCTAssertNil(again.note(c.noteID)?.document.board)
        XCTAssertTrue(again.unlock(password: "prova"))
        XCTAssertEqual(again.note(c.noteID)?.document.board?.cards.count, 4)
        again.setLocked(false, for: c.noteID)
        XCTAssertEqual(again.note(try XCTUnwrap(again.duplicate(c.noteID)))?.document, c.document)
    }

    func testExport() throws {
        var board = Board.standard
        var card = Board.Card("Dentista", state: board.states[2].id, tags: [board.groups[0].tags[2].id], due: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        card.notes = "portare la lastra"
        board.cards = [Board.Card("Email", state: board.states[0].id), card]
        let document = NoteDocument(paragraphs: [Paragraph(.title, "Lavori")], board: board)
        XCTAssertEqual(Markdown.export(document), "# Lavori\n## Da fare\n- [ ] Email\n## Fatto\n- [x] Dentista (scadenza 23 dicembre 2026, Bassa)\nportare la lastra")
        XCTAssertFalse(document.hasChecklist)
        XCTAssertTrue(document.plainText.contains("portare la lastra"))
        let lib = Library(root: root), id = lib.addNote(document: document), pdf = root.appending(path: "a.pdf")
        XCTAssertTrue(Export.writePDF(lib.note(id)!, lib, to: pdf))
        XCTAssertGreaterThan(try Data(contentsOf: pdf).count, 1000)
    }

    func testTolerantReading() throws {
        let old = try JSONDecoder().decode(NoteDocument.self, from: Data(#"{"paragraphs":[]}"#.utf8))
        XCTAssertNil(old.board)
        let s = UUID(), json = #"{"states":[{"id":"\#(s)","name":"X","color":"futuro","phase":"boh"}],"cards":[{"id":"\#(UUID())","state":"\#(UUID())"}]}"#
        let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
        XCTAssertEqual(board.states[0].tint, .gray)
        XCTAssertEqual(board.cards[0].state, s, "senza stato torna nella prima colonna")
    }

    func testNewFiles() {
        let nav = Navigator(library: Library(root: root))
        nav.newNote(.board)
        let board = nav.selection.first!
        XCTAssertNotNil(nav.current?.document.board)
        XCTAssertEqual(nav.current?.displayTitle, "Nuova bacheca")
        nav.newNote()
        XCTAssertNil(nav.current?.document.board)
        XCTAssertNil(nav.library.note(board), "una bacheca mai toccata non resta")
        nav.newNote(.board)
        let c = BoardController(noteID: nav.selection.first!, library: nav.library)
        nav.page = c
        c.startDraft(); c.draft?.text = "unica"
        nav.newNote()
        XCTAssertEqual(nav.library.note(c.noteID)?.document.board?.cards.count, 1)
    }

    func testCalendarDays() {
        for m in 1...12 {
            let days = BoardCalendar.days(of: Calendar.current.date(from: DateComponents(year: 2026, month: m, day: 15))!)
            XCTAssertEqual(days.count % 7, 0)
            XCTAssertEqual(Calendar.current.component(.weekday, from: days[0]), 2)
            XCTAssertEqual(days.filter { Calendar.current.component(.month, from: $0) == m }.count, Calendar.current.range(of: .day, in: .month, for: days[10])!.count)
        }
    }
}
