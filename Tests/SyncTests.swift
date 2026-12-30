import XCTest
@testable import Coordinator

@MainActor
final class SyncTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() async throws { Library.flush(); try? FileManager.default.removeItem(at: dir) }

    // MARK: Calendario

    private final class FakeCalendar: CalendarStore {
        var isAvailable = true
        var events: [String: CalendarEvent] = [:]
        var saves = 0
        func event(_ id: String) -> CalendarEvent? { events[id] }
        func find(url: String, near date: Date) -> CalendarEvent? { events.values.first { $0.url == url } }
        func save(_ entry: CalendarEntry, notes: String, url: String, id: String?) throws -> String {
            saves += 1
            let id = id ?? UUID().uuidString
            events[id] = CalendarEvent(id: id, entry: entry, url: url)
            return id
        }
        func remove(_ id: String) throws { events[id] = nil }
    }

    private func board(_ lib: Library, _ titles: [String]) -> UUID {
        var board = Board.standard
        board.cards = titles.enumerated().map { i, title in Board.Card(title, state: board.states[0].id, due: BoardController.noon(.now.addingTimeInterval(Double(i + 1) * 86_400))) }
        return lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Studio")], board: board))
    }
    private func edit(_ lib: Library, _ id: UUID, _ work: (inout Board) -> Void) {
        var d = lib.note(id)!.document
        work(&d.board!)
        lib.setDocument(d, for: id)
    }

    func testCalendarBothWays() {
        let lib = Library(root: dir), store = FakeCalendar(), sync = CalendarSync(library: lib, store: store), id = board(lib, ["Uno", "Due"])
        func cards() -> [Board.Card] { lib.note(id)!.document.board!.cards }
        sync.run()
        XCTAssertTrue(store.events.isEmpty, "spento non scrive")
        sync.rule.isOn = true
        sync.run()
        XCTAssertEqual(Set(store.events.values.map(\.entry.title)), ["Uno", "Due"])
        XCTAssertTrue(store.events.values.allSatisfy(\.entry.allDay))
        let saves = store.saves
        sync.run()
        XCTAssertEqual(store.saves, saves, "senza modifiche non riscrive")
        // Dall'attività al calendario.
        edit(lib, id) { $0.cards[0].time = 9 * 60 + 30 }
        sync.run()
        let event = sync.records[cards()[0].id]!.event
        XCTAssertEqual(store.events[event]?.entry.start, cards()[0].moment)
        XCTAssertEqual(store.events[event]?.entry.allDay, false)
        // Dal calendario all'attività.
        let moved = Calendar.current.date(byAdding: .day, value: 3, to: cards()[0].moment!)!.addingTimeInterval(1800)
        store.events[event]!.entry = CalendarEntry(title: "Uno nuovo", start: moved, allDay: false)
        sync.run()
        XCTAssertEqual(cards()[0].title, "Uno nuovo")
        XCTAssertEqual(cards()[0].moment, moved)
        // Completata: il segno sta solo nel calendario.
        edit(lib, id) { b in b.move(b.cards[0].id, to: b.states[2].id) }
        sync.run()
        XCTAssertEqual(store.events[event]?.entry.title, "✓ Uno nuovo")
        store.events[event]!.entry.title = "Uno ancora"
        sync.run()
        XCTAssertEqual(store.events[event]?.entry.title, "✓ Uno ancora")
        XCTAssertEqual(cards().first { $0.title == "Uno ancora" } != nil, true)
        // Le scelte sopravvivono a un riavvio.
        let again = CalendarSync(library: lib, store: store)
        XCTAssertEqual(again.records, sync.records)
        XCTAssertEqual(again.rule, sync.rule)
        // Un evento eliminato da Calendario non torna, e l'attività resta.
        store.events[event] = nil
        sync.run()
        XCTAssertNil(store.events[event])
        XCTAssertEqual(store.events.count, 1)
        XCTAssertEqual(cards().count, 2)
        // Un calendario sparito non cancella nulla.
        let before = lib.note(id)!.document
        store.isAvailable = false
        store.events = [:]
        sync.run()
        XCTAssertEqual(lib.note(id)!.document, before)
        store.isAvailable = true
        edit(lib, id) { $0.cards.removeAll() }
        sync.run()
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertTrue(sync.records.isEmpty)
    }

    func testCalendarChoice() {
        let lib = Library(root: dir), store = FakeCalendar(), sync = CalendarSync(library: lib, store: store), a = board(lib, ["A1", "A2", "A3"]), b = board(lib, ["B1"])
        func titles() -> Set<String> { sync.run(); return Set(store.events.values.map(\.entry.title)) }
        sync.rule = CalendarRule(isOn: true, mode: .some)
        XCTAssertEqual(titles(), [], "senza categorie scelte non ne passa nessuna")
        sync.rule.boards = [b]
        XCTAssertEqual(titles(), ["B1"])
        let made = lib.note(a)!.document.board!, tag = made.groups[0].tags[0].id
        edit(lib, a) { $0.cards[0].tags = [tag] }
        sync.rule = CalendarRule(isOn: true, mode: .some, tags: [tag])
        XCTAssertEqual(titles(), ["A1"])
        sync.rule = CalendarRule(isOn: true, mode: .some, boards: [a], states: [made.states[1].id])
        edit(lib, a) { $0.cards[1].state = made.states[1].id }
        XCTAssertEqual(titles(), ["A2"])
        // La scelta a mano vale di più, in entrambi i sensi.
        edit(lib, a) { $0.cards[1].calendar = false; $0.cards[2].calendar = true }
        XCTAssertEqual(titles(), ["A3"])
        sync.rule.mode = .manual
        XCTAssertEqual(titles(), ["A3"])
        sync.rule.mode = .all
        XCTAssertEqual(titles(), ["A1", "A3", "B1"])
        sync.removeAll()
        XCTAssertTrue(store.events.isEmpty)
    }

    /// Una bacheca aperta con modifiche in attesa non le perde e non annulla quelle del calendario.
    func testCalendarWithOpenBoard() {
        let lib = Library(root: dir), store = FakeCalendar(), sync = CalendarSync(library: lib, store: store), id = board(lib, ["Uno"])
        sync.rule.isOn = true
        let page = BoardController(noteID: id, library: lib)
        page.edit { $0.cards[0].notes = "scritta adesso" }
        sync.run()
        XCTAssertEqual(lib.note(id)?.document.board?.cards[0].notes, "scritta adesso")
        XCTAssertEqual(page.document, lib.note(id)?.document)
    }

    // MARK: Cartella condivisa

    private func start(_ sync: FolderSync, _ folder: URL) async {
        sync.start(in: folder)
        for _ in 0..<400 where sync.last == nil && sync.problem == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func text(_ title: String, _ body: String) -> NoteDocument { NoteDocument(paragraphs: [Paragraph(.title, title), Paragraph(.body, body)]) }

    func testFolderTwoMacs() async throws {
        let shared = dir.appending(path: "drive"), fm = FileManager.default
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        let one = Library(root: dir.appending(path: "uno")), two = Library(root: dir.appending(path: "due"))
        let a = one.addNote(document: text("Analisi", "x")), folder = one.addFolder("Uni")
        one.move([a], to: folder)
        let file = try XCTUnwrap(one.addFile(Data("allegato".utf8), named: "è un file.txt", to: a))
        let b = two.addNote(document: text("Fisica", "y"))
        let first = FolderSync(library: one), second = FolderSync(library: two)
        await start(first, shared)
        await start(second, shared)
        await first.run()
        XCTAssertNil(first.problem); XCTAssertNil(second.problem)
        for lib in [one, two] {
            XCTAssertEqual(Set(lib.notes.map(\.id)), [a, b])
            XCTAssertEqual(lib.folders.map(\.name), ["Uni"])
            XCTAssertEqual(lib.fileData(file, in: a), Data("allegato".utf8))
        }
        XCTAssertEqual(two.note(a), one.note(a))
        // Una modifica passa, senza copie.
        two.setDocument(text("Analisi", "cambiata"), for: a)
        await second.run(); await first.run()
        XCTAssertEqual(one.note(a)?.document, text("Analisi", "cambiata"))
        XCTAssertEqual(one.notes.count, 2)
        // Modificata da entrambe: vince l'ultima, l'altra resta come copia su tutti e due.
        one.setDocument(text("Analisi", "da uno"), for: a)
        try await Task.sleep(for: .milliseconds(20))
        two.setDocument(text("Analisi", "da due"), for: a)
        await first.run(); await second.run(); await first.run()
        for lib in [one, two] {
            XCTAssertEqual(lib.note(a)?.document, text("Analisi", "da due"))
            XCTAssertEqual(lib.notes.count, 3)
            XCTAssertEqual(lib.notes.first { $0.title.contains("copia in conflitto") }?.document.paragraphs[1].text, "da uno")
        }
        // Eliminazione definitiva: dove la nota era nel cestino sparisce.
        one.trash([b])
        await first.run(); await second.run()
        XCTAssertNotNil(two.note(b)?.deleted)
        one.erase(b)
        await first.run(); await second.run()
        XCTAssertNil(two.note(b))
        // Tutto fermo: un altro giro non cambia nulla.
        let states = (first.state, second.state)
        await first.run(); await second.run()
        XCTAssertEqual(first.state, states.0)
        XCTAssertEqual(second.state, states.1)
        XCTAssertEqual(Library(root: two.root).notes.count, 2, "sul disco è uguale")
    }

    func testFolderDeletionBecomesTrash() async throws {
        let shared = dir.appending(path: "drive")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let lib = Library(root: dir.appending(path: "uno")), id = lib.addNote(document: text("Nota", "x")), sync = FolderSync(library: lib)
        await start(sync, shared)
        try FileManager.default.removeItem(at: URL(filePath: sync.state!.folder).appending(path: "Notes/\(id.uuidString).json"))
        await sync.run()
        XCTAssertNotNil(lib.note(id)?.deleted, "non era nel cestino: ci passa invece di sparire")
    }

    /// Cartella scollegata, svuotata o sostituita: qui non si elimina nulla.
    func testFolderGuards() async throws {
        let shared = dir.appending(path: "drive"), fm = FileManager.default
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        let lib = Library(root: dir.appending(path: "uno")), sync = FolderSync(library: lib)
        for i in 0..<12 { lib.addNote(document: text("Nota \(i)", "x")) }
        await start(sync, shared)
        let folder = URL(filePath: sync.state!.folder), notes = folder.appending(path: "Notes")
        for name in try fm.contentsOfDirectory(atPath: notes.path).prefix(9) { try fm.removeItem(at: notes.appending(path: name)) }
        await sync.run()
        XCTAssertNotNil(sync.problem)
        XCTAssertEqual(lib.notes.count { $0.deleted == nil }, 12)
        try fm.moveItem(at: folder, to: dir.appending(path: "via"))
        await sync.run()
        XCTAssertNotNil(sync.problem)
        XCTAssertFalse(fm.fileExists(atPath: folder.path), "non ricrea la cartella da sola")
        XCTAssertEqual(lib.notes.count { $0.deleted == nil }, 12)
        // Una cartella con quel nome ma altri file dentro non si tocca.
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mio".utf8).write(to: folder.appending(path: "tesi.txt"))
        sync.stop()
        sync.start(in: shared)
        XCTAssertNil(sync.state)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), ["tesi.txt"])
    }

    func testFolderLockedNotes() async throws {
        let shared = dir.appending(path: "drive")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let one = Library(root: dir.appending(path: "uno")), two = Library(root: dir.appending(path: "due"))
        let id = one.addNote(document: text("Segreta", "parola-segretissima"))
        one.createPassword("prova")
        one.setLocked(true, for: id)
        let first = FolderSync(library: one), second = FolderSync(library: two)
        await start(first, shared); await start(second, shared)
        let data = try Data(contentsOf: URL(filePath: first.state!.folder).appending(path: "Notes/\(id.uuidString).json"))
        XCTAssertNil(data.range(of: Data("segretissima".utf8)))
        XCTAssertTrue(two.unlock(password: "prova"))
        XCTAssertEqual(two.note(id)?.document, text("Segreta", "parola-segretissima"))
        // Con la nota sbloccata una modifica arriva leggibile.
        one.setDocument(text("Segreta", "altra"), for: id)
        await first.run(); await second.run()
        XCTAssertEqual(two.note(id)?.document, text("Segreta", "altra"))
        // Due password diverse: ci si ferma.
        let three = Library(root: dir.appending(path: "tre"))
        three.createPassword("diversa")
        let third = FolderSync(library: three)
        await start(third, shared)
        XCTAssertNotNil(third.problem)
        XCTAssertTrue(three.notes.isEmpty)
    }

    func testMergedFolders() throws {
        let a = Folder(name: "A"), b = Folder(name: "B"), c = Folder(name: "C")
        var renamed = a; renamed.name = "A2"
        let base = Library.Index(folders: [a, b], vault: nil)
        let out = try FolderSync.merged(Library.Index(folders: [renamed, b], vault: nil), Library.Index(folders: [a, c], vault: nil), base)
        XCTAssertEqual(out.folders.map(\.name), ["A2", "C"], "rinominata qui, B eliminata e C aggiunta di là")
    }

    // MARK: Email

    private let calendar = Calendar.current
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private func mail(_ subject: String, _ body: String, from: String = "Segreteria <noreply@ateneo.example>") -> MailMessage {
        MailMessage(id: UUID().uuidString + "@example", subject: subject, sender: from, date: day(2026, 12, 30), body: body)
    }

    func testReader() {
        let exam = MailReader.read(mail("Re: [Esami] Conferma prenotazione esame Analisi 2", """
        Gentile studente,
        la prenotazione è stata effettuata il 30/12/2026 alle 10:15.
        Insegnamento: Analisi matematica 2
        L'appello si terrà il giorno 18 gennaio 2027 alle ore 9.30.
        Aula: 3B, primo piano
        Le iscrizioni chiudono il 14/01/2027.
        """))
        XCTAssertEqual(exam.title, "Conferma prenotazione esame Analisi 2")
        XCTAssertEqual(exam.due, day(2027, 1, 18))
        XCTAssertEqual(exam.time, 570)
        XCTAssertTrue(exam.details.contains("Aula: 3B, primo piano"))
        XCTAssertTrue(exam.details.contains("Insegnamento: Analisi matematica 2"))

        func when(_ text: String) -> (Date?, Int?) { let r = MailReader.date(in: text, received: day(2026, 12, 30)); return (r?.day, r?.time) }
        for (text, date, time) in [
            ("Data: 05/02/2027\nOra: 14:00", day(2027, 2, 5), 840), ("esame 5.2.27 ore 8", day(2027, 2, 5), 480), ("Scadenza 2027-03-01", day(2027, 3, 1), nil),
            ("consegna entro il 3 febbraio", day(2027, 2, 3), nil), ("ci vediamo domani alle 15:30", day(2026, 12, 31), 930), ("The exam is on February 9th, 2027 at 11:00", day(2027, 2, 9), 660),
            ("si terrà il 1° marzo 2027, dalle 9:00 alle 11:00", day(2027, 3, 1), 540),
        ] as [(String, Date, Int?)] {
            XCTAssertEqual(when(text).0, date, text)
            XCTAssertEqual(when(text).1, time, text)
        }
        for text in ["Pagato il 12/11/2026", "Codice 31/02/2027", "Tel. 012 34 56 789", "Nessuna data", "Sconto del 20 per 3 mesi"] { XCTAssertNil(when(text).0, text) }
    }

    func testRules() async {
        let lib = Library(root: dir), id = board(lib, []), rules = MailRules(library: lib)
        func cards() -> [Board.Card] { lib.note(id)!.document.board!.cards }
        var inbox = [mail("Prenotazione esame", "Esame il 18/01/2027 ore 9:30"), mail("Newsletter", "niente esami qui"), mail("Prenotazione esame", "Esame il 18/01/2027", from: "Altro <x@altro.example>")]
        var opened: [String] = []
        rules.isAvailable = { true }
        rules.recent = { inbox.map { var m = $0; m.body = ""; return m } }
        rules.body = { m in opened.append(m.id); return inbox.first { $0.id == m.id }!.body }
        var rule = MailRule(sender: "ateneo.example, altra", words: "Prenotazione", board: id, since: day(2026, 12, 1))
        XCTAssertTrue(rule.isComplete)
        rules.rules = [rule]
        await rules.run()
        XCTAssertEqual(cards().map(\.title), ["Prenotazione esame"])
        XCTAssertEqual(cards()[0].due, day(2027, 1, 18))
        XCTAssertEqual(cards()[0].time, 570)
        XCTAssertTrue(cards()[0].review)
        XCTAssertEqual(cards()[0].links, [inbox[0].link])
        XCTAssertEqual(opened.count, 2, "si legge solo il testo delle email del mittente giusto")
        // Non torna dopo averla eliminata, neanche riaprendo l'app.
        edit(lib, id) { $0.cards = [] }
        await rules.run()
        let again = MailRules(library: lib)
        again.isAvailable = { true }; again.recent = rules.recent; again.body = rules.body
        XCTAssertEqual(again.rules, rules.rules)
        await again.run()
        XCTAssertTrue(cards().isEmpty)
        // Le email più vecchie della regola si propongono solo nella prova.
        rule.since = day(2027, 1, 1)
        rule.words = ""
        again.rules = [rule]
        inbox.append(mail("Orario", "x"))
        await again.run()
        XCTAssertTrue(cards().isEmpty)
        let matches = await again.test(rule)
        XCTAssertEqual(matches.count, 3)
        XCTAssertTrue(again.add(matches[0].message, by: rule))
        XCTAssertFalse(again.add(matches[0].message, by: rule), "una volta sola per email")
        // Un errore di Mail si vede e non segna le email come già lette.
        inbox.append(mail("Dopo", "y"))
        again.recent = { throw MailBridge.Failure(errorDescription: "Mail non risponde") }
        await again.run()
        XCTAssertEqual(again.problem, "Mail non risponde")
    }

    func testMailOutput() {
        let f = MailBridge.field, r = MailBridge.row, now = day(2026, 12, 30)
        let out = "abc@x\(f)3600\(f)Anna <a@x>\(f)Ciao, \"mondo\"\(f)2\(f)815\(r)def@x\(f)1,0E+3\(f)B\(f)\(r)"
        let found = MailBridge.parse(out, now: now)
        XCTAssertEqual(found.map(\.id), ["abc@x", "def@x"])
        XCTAssertEqual(found[0].date, now.addingTimeInterval(-3600))
        XCTAssertEqual([found[0].box, found[0].number], [2, 815])
        XCTAssertEqual(found[1].date, now.addingTimeInterval(-1000))
    }
}
