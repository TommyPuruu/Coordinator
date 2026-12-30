import AppKit
import Observation

/// Collega una bacheca ai comandi dell'interfaccia e all'archivio, come `EditorController` per le note di testo.
@MainActor @Observable
final class BoardController: PageController {
    /// Attività che si sta scrivendo. Entra nella bacheca solo quando ha un titolo.
    struct Draft: Equatable { var state: UUID; var due: Date?; var text = "" }

    @ObservationIgnored let drag = BoardDrag()

    var selected: UUID?
    /// Attività aperta nel riquadro.
    var opened: UUID?
    var draft: Draft?
    /// Stato di cui si sta scrivendo il nome.
    var renaming: UUID?
    /// Stato di cui si sta scegliendo l'icona.
    var choosingIcon: UUID?
    var isSearching = false { didSet { if !isSearching { search = "" } } }
    var search = ""
    var options: BoardOptions { didSet { if options != oldValue { Self.store(options, for: noteID) } } }

    override init(noteID: UUID, library: Library) {
        options = UserDefaults.standard.data(forKey: Self.key(noteID)).flatMap { try? JSONDecoder().decode(BoardOptions.self, from: $0) } ?? BoardOptions()
        super.init(noteID: noteID, library: library)
    }

    static func key(_ id: UUID) -> String { "board." + id.uuidString }
    private static func store(_ options: BoardOptions, for id: UUID) {
        if options == BoardOptions() { UserDefaults.standard.removeObject(forKey: key(id)) }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: key(id)) }
    }

    var board: Board { document.board ?? .standard }
    var cards: [Board.Card] { options.cards(board, search: search) }
    func cards(in state: UUID) -> [Board.Card] { cards.filter { $0.state == state } }

    // MARK: Modifiche

    func edit(_ key: String? = nil, _ work: (inout Board) -> Void) {
        change(key) { d in
            var board = d.board ?? .standard
            work(&board)
            d.board = board
        }
    }

    override func forgetMissing() {
        if board.card(selected) == nil { selected = nil }
        if board.card(opened) == nil { opened = nil }
        if board.state(renaming) == nil { renaming = nil }
        if board.state(choosingIcon) == nil { choosingIcon = nil }
        if let d = draft, board.state(d.state) == nil { draft = nil }
    }

    /// Prima di lasciare la bacheca: anche un'attività scritta a metà va conservata.
    override func finish() { commitDraft(); super.finish() }

    // MARK: Attività

    func startDraft(in state: UUID? = nil, due: Date? = nil) {
        guard isEditable else { return }
        commitDraft()
        opened = nil
        draft = Draft(state: state ?? board.card(selected)?.state ?? board.states[0].id, due: due)
        selected = nil
    }

    /// Aggiunge l'attività scritta. Con `again` ne prepara subito un'altra sotto.
    func commitDraft(again: Bool = false) {
        guard let d = draft else { return }
        let title = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = again && !title.isEmpty ? Draft(state: d.state, due: d.due) : nil
        guard !title.isEmpty else { return }
        let card = Board.Card(title, state: d.state, due: d.due)
        edit { $0.cards.append(card) }
        selected = draft == nil ? card.id : nil
    }

    /// Porta in vista un'attività, anche se un filtro la nasconde.
    func reveal(_ id: UUID) {
        guard board.card(id) != nil else { return }
        if !cards.contains(where: { $0.id == id }) { options.filter = []; options.hideDone = false; isSearching = false }
        selected = id
        opened = id
    }

    /// Allega un file, un'email o una pagina a un'attività.
    func attach(_ link: Link, to id: UUID) {
        edit { $0.update(id) { card in if !card.links.contains(where: { $0.url == link.url }) { card.links.append(link) } } }
    }

    /// Nuova attività da un file o da un'email lasciati su una colonna.
    func add(_ link: Link, in state: UUID) {
        guard isEditable else { return }
        var card = Board.Card(link.title, state: state)
        card.links = [link]
        edit { $0.cards.append(card) }
        selected = card.id
    }

    func remove(_ id: UUID) {
        // La selezione passa all'attività vicina, così si può continuare da tastiera.
        let column = board.card(id).map { cards(in: $0.state).map(\.id) } ?? []
        let i = column.firstIndex(of: id) ?? 0, rest = column.filter { $0 != id }
        edit { $0.cards.removeAll { $0.id == id } }
        opened = nil
        selected = rest.isEmpty ? nil : rest[min(i, rest.count - 1)]
    }

    func duplicate(_ id: UUID) {
        guard var copy = board.card(id) else { return }
        copy.id = UUID()
        edit { b in
            let i = b.cards.firstIndex { $0.id == id } ?? b.cards.count - 1
            b.cards.insert(copy, at: i + 1)
        }
        selected = copy.id
    }

    /// Mette l'attività davanti a un'altra o in fondo. Con un ordinamento attivo cambia solo lo stato.
    func place(_ id: UUID, in state: UUID, before: UUID?) {
        selected = id
        if options.sort != .manual, board.card(id)?.state == state { return }
        edit { $0.move(id, to: state, before: options.sort == .manual ? before : nil) }
    }

    /// Sposta una colonna subito prima o subito dopo un'altra.
    func place(column id: UUID, beside other: UUID, after: Bool) {
        guard id != other else { return }
        let rest = board.states.map(\.id).filter { $0 != id }
        guard let i = rest.firstIndex(of: other) else { return }
        edit { $0.moveState(id, before: after ? (i + 1 < rest.count ? rest[i + 1] : nil) : other) }
    }

    /// Sposta di una posizione tra le attività visibili della colonna.
    func shift(_ id: UUID, by step: Int) {
        guard options.sort == .manual, let card = board.card(id) else { return }
        let column = cards(in: card.state).map(\.id)
        guard let i = column.firstIndex(of: id), column.indices.contains(i + step) else { return }
        let next = step < 0 ? i + step : i + step + 1
        place(id, in: card.state, before: column.indices.contains(next) ? column[next] : nil)
    }

    /// Sposta l'attività selezionata nello stato vicino.
    func shiftState(_ id: UUID, by step: Int) {
        guard let card = board.card(id), let i = board.states.firstIndex(where: { $0.id == card.state }), board.states.indices.contains(i + step) else { return }
        let target = board.states[i + step].id
        edit { $0.move(id, to: target) }
    }

    /// Sposta la selezione con le frecce, senza muovere le attività.
    func select(_ dx: Int, _ dy: Int) {
        let columns = board.states.map { cards(in: $0.id).map(\.id) }
        guard let c = columns.firstIndex(where: { $0.contains { $0 == selected } }), let r = columns[c].firstIndex(where: { $0 == selected }) else {
            selected = columns.first { !$0.isEmpty }?.first
            return
        }
        if dx == 0 { if columns[c].indices.contains(r + dy) { selected = columns[c][r + dy] }; return }
        var i = c + dx
        while columns.indices.contains(i) {
            if !columns[i].isEmpty { selected = columns[i][min(r, columns[i].count - 1)]; return }
            i += dx
        }
    }

    func addState() {
        let state = Board.Label("Nuovo stato", .purple, .doing)
        edit { $0.states.append(state) }
        renaming = state.id
    }

    static func noon(_ date: Date) -> Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date }
}
