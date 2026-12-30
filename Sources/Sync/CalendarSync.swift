import AppKit
import EventKit
import Observation

/// Quali attività finiscono nel calendario. La scelta fatta su una singola attività vale più di questa regola.
struct CalendarRule: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case all, some, manual
        var label: String { switch self { case .all: "Tutte le attività con una scadenza"; case .some: "Solo certe categorie"; case .manual: "Solo quelle che scelgo io" } }
    }
    var isOn = false
    var mode = Mode.all
    /// Bacheche, stati e tag. Dentro ogni gruppo ne basta uno; un gruppo vuoto non limita nulla.
    var boards: Set<UUID> = []
    var states: Set<UUID> = []
    var tags: Set<UUID> = []
    /// Calendario di Apple in cui scrivere.
    var calendar: String?

    func includes(_ card: Board.Card, in board: UUID) -> Bool {
        if let choice = card.calendar { return choice }
        switch mode {
        case .all: return true
        case .manual: return false
        case .some:
            guard !(boards.isEmpty && states.isEmpty && tags.isEmpty) else { return false }
            return (boards.isEmpty || boards.contains(board)) && (states.isEmpty || states.contains(card.state)) && (tags.isEmpty || !tags.isDisjoint(with: card.tags))
        }
    }
}

/// Ciò che un'attività e il suo evento hanno in comune.
struct CalendarEntry: Codable, Equatable, Sendable {
    var title: String
    /// Inizio del giorno, o l'istante se c'è un'ora.
    var start: Date
    var allDay: Bool
}

struct CalendarEvent: Equatable { var id: String; var entry: CalendarEntry; var url: String? }

/// Il calendario visto dalla sincronizzazione. Nei test è un elenco in memoria.
@MainActor protocol CalendarStore: AnyObject {
    /// Falso se il calendario scelto non c'è (più): in quel caso non si tocca nulla.
    var isAvailable: Bool { get }
    func event(_ id: String) -> CalendarEvent?
    /// Cerca un evento dal suo indirizzo, vicino al giorno indicato.
    func find(url: String, near date: Date) -> CalendarEvent?
    func save(_ entry: CalendarEntry, notes: String, url: String, id: String?) throws -> String
    func remove(_ id: String) throws
}

/// Tiene allineate le scadenze delle attività e gli eventi di un calendario di Apple, nei due sensi.
@MainActor @Observable
final class CalendarSync {
    struct Record: Codable, Equatable {
        var event: String
        var board: UUID
        /// Com'erano l'attività e l'evento l'ultima volta che coincidevano.
        var entry: CalendarEntry
        var notes = ""
        /// L'evento è stato eliminato da Calendario: non si ricrea finché l'attività non cambia.
        var dropped = false
    }

    private let library: Library
    private let store: CalendarStore
    private(set) var problem: String?
    var rule: CalendarRule { didSet { if rule != oldValue { write(); onRule() } } }
    @ObservationIgnored var onRule: () -> Void = {}
    @ObservationIgnored private(set) var records: [UUID: Record]
    private var url: URL { library.root.appending(path: "calendar.json") }
    private struct Stored: Codable { var rule: CalendarRule; var records: [UUID: Record] }

    init(library: Library, store: CalendarStore) {
        self.library = library
        self.store = store
        let stored = (try? Data(contentsOf: library.root.appending(path: "calendar.json"))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        rule = stored?.rule ?? CalendarRule()
        records = stored?.records ?? [:]
    }

    private func write() {
        do { try JSONEncoder().encode(Stored(rule: rule, records: records)).write(to: url, options: .atomic) }
        catch { problem = "Impossibile salvare le scelte del calendario: \(error.localizedDescription)" }
    }

    static let doneMark = "✓ "

    static func entry(_ card: Board.Card, done: Bool) -> CalendarEntry? {
        guard let start = card.moment else { return nil }
        return CalendarEntry(title: (done ? doneMark : "") + (card.title.isEmpty ? "Senza titolo" : card.title), start: start, allDay: card.time == nil)
    }

    /// Porta le modifiche da una parte all'altra. Se sono cambiate entrambe vince l'attività.
    func run() {
        guard rule.isOn, store.isAvailable else { return }
        problem = nil
        library.savePages()
        var next = records, seen = Set<UUID>()
        for note in library.notes where note.deleted == nil && !note.locked {
            guard let board = note.document.board else { continue }
            var edited = board
            for card in board.cards {
                guard rule.includes(card, in: note.id), let mine = Self.entry(card, done: board.isDone(card)) else { continue }
                seen.insert(card.id)
                let address = Link.address(note.id, card: card.id)
                guard let record = next[card.id] else {
                    // Senza ricordo dell'evento (per esempio su un altro Mac) lo si cerca prima di farne uno nuovo.
                    let known = store.find(url: address, near: mine.start)?.id
                    save(mine, card, note.id, address, known, &next)
                    continue
                }
                guard let event = store.event(record.event) ?? store.find(url: address, near: record.entry.start) else {
                    if record.dropped, record.entry == mine { continue }
                    if record.entry == mine { next[card.id]?.dropped = true } else { save(mine, card, note.id, address, nil, &next) }
                    continue
                }
                if mine != record.entry || card.notes != record.notes || record.board != note.id { save(mine, card, note.id, address, event.id, &next) }
                else if event.entry != record.entry {
                    edited.update(card.id) { Self.apply(event.entry, to: &$0) }
                    // Il segno di completamento lo mette solo la bacheca.
                    let back = edited.card(card.id).flatMap { Self.entry($0, done: board.isDone($0)) } ?? event.entry
                    next[card.id] = Record(event: event.id, board: note.id, entry: event.entry, notes: card.notes)
                    if back != event.entry, let fixed = edited.card(card.id) { save(back, fixed, note.id, address, event.id, &next) }
                } else if event.id != record.event { next[card.id]?.event = event.id }
            }
            if edited != board {
                var document = note.document
                document.board = edited
                library.setDocument(document, for: note.id)
            }
        }
        // Attività eliminate, escluse o senza più scadenza: il loro evento sparisce.
        for (id, record) in next where !seen.contains(id) {
            do {
                if let event = store.event(record.event) { try store.remove(event.id) }
                next[id] = nil
            } catch { problem = error.localizedDescription }
        }
        if next != records { records = next; write() }
    }

    private func save(_ entry: CalendarEntry, _ card: Board.Card, _ board: UUID, _ address: String, _ id: String?, _ next: inout [UUID: Record]) {
        do { next[card.id] = Record(event: try store.save(entry, notes: card.notes, url: address, id: id), board: board, entry: entry, notes: card.notes) }
        catch { problem = "Impossibile scrivere «\(entry.title)» nel calendario: \(error.localizedDescription)" }
    }

    static func apply(_ entry: CalendarEntry, to card: inout Board.Card) {
        var title = entry.title
        if title.hasPrefix(doneMark) { title.removeFirst(doneMark.count) }
        if !title.isEmpty, title != "Senza titolo" { card.title = title }
        card.due = BoardController.noon(entry.start)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: entry.start)
        card.time = entry.allDay ? nil : (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Toglie dal calendario tutti gli eventi creati da Coordinator. Serve quando si spegne o si cambia calendario.
    func removeAll() {
        for (id, record) in records {
            do {
                if let event = store.event(record.event) { try store.remove(event.id) }
                records[id] = nil
            } catch { problem = error.localizedDescription }
        }
        write()
    }
}

/// Il calendario vero, attraverso EventKit. Vede tutti gli account di Calendario, compreso Google.
@MainActor final class AppleCalendar: CalendarStore {
    let store = EKEventStore()
    /// Identificativo del calendario scelto.
    var chosen: () -> String? = { nil }

    static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    func askAccess() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    /// Calendari in cui si può scrivere.
    var calendars: [EKCalendar] { Self.isAllowed ? store.calendars(for: .event).filter(\.allowsContentModifications).sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) } : [] }
    private var calendar: EKCalendar? { Self.isAllowed ? chosen().flatMap(store.calendar(withIdentifier:)) : nil }
    var isAvailable: Bool { calendar != nil }

    /// Crea un calendario apposito, nello stesso account di quello predefinito.
    func makeCalendar(named name: String) throws -> String {
        let new = EKCalendar(for: .event, eventStore: store)
        new.title = name
        new.cgColor = NSColor(Theme.cyan.color).cgColor
        let sources = [store.defaultCalendarForNewEvents?.source] + store.sources.filter { $0.sourceType == .calDAV || $0.sourceType == .local }
        var last: Error?
        // Non tutti gli account permettono di aggiungere calendari: si prova il successivo.
        for source in sources.compactMap(\.self) {
            new.source = source
            do { try store.saveCalendar(new, commit: true); return new.calendarIdentifier } catch { last = error }
        }
        throw last ?? CocoaError(.featureUnsupported)
    }

    private func made(_ event: EKEvent) -> CalendarEvent {
        // Un evento di tutto il giorno conta dall'inizio del suo giorno.
        CalendarEvent(id: event.eventIdentifier, entry: CalendarEntry(title: event.title ?? "", start: event.isAllDay ? Calendar.current.startOfDay(for: event.startDate) : event.startDate, allDay: event.isAllDay), url: event.url?.absoluteString)
    }

    func event(_ id: String) -> CalendarEvent? {
        guard let event = store.event(withIdentifier: id), event.calendar?.calendarIdentifier == chosen() else { return nil }
        return made(event)
    }

    func find(url: String, near date: Date) -> CalendarEvent? {
        guard let calendar else { return nil }
        let year = 366 * 86_400.0
        return store.events(matching: store.predicateForEvents(withStart: date - year, end: date + year, calendars: [calendar])).first { $0.url?.absoluteString == url }.map(made)
    }

    func save(_ entry: CalendarEntry, notes: String, url: String, id: String?) throws -> String {
        let old = id.flatMap(store.event(withIdentifier:)), event = old ?? EKEvent(eventStore: store)
        // La durata scelta in Calendario resta; un evento nuovo dura un'ora.
        let length = old.map { $0.isAllDay == entry.allDay ? $0.endDate.timeIntervalSince($0.startDate) : 3600 } ?? 3600
        if old == nil { event.calendar = calendar }
        event.title = entry.title
        event.isAllDay = entry.allDay
        event.startDate = entry.start
        event.endDate = entry.allDay && old?.isAllDay != true ? entry.start : entry.start.addingTimeInterval(length)
        event.notes = notes.isEmpty ? nil : notes
        event.url = URL(string: url)
        try store.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    func remove(_ id: String) throws { if let event = store.event(withIdentifier: id) { try store.remove(event, span: .thisEvent, commit: true) } }
}
