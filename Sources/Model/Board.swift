import Foundation

/// Contenuto di una bacheca kanban: gli stati sono le colonne, i gruppi raccolgono i tag delle attività.
struct Board: Codable, Equatable, Sendable {
    var states: [Label]
    var groups: [TagGroup]
    /// L'ordine nell'elenco è anche l'ordine manuale dentro ogni colonna.
    var cards: [Card] = []

    /// Uno stato oppure un tag. Colore e fase restano testo libero: un nome sconosciuto non deve impedire di leggere la nota.
    struct Label: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        var color: String
        var phase: String?
        /// Icona scelta per uno stato. Senza, si usa il simbolo della fase.
        var icon: String?

        var tint: Tint { get { Tint(rawValue: color) ?? .gray } set { color = newValue.rawValue } }
        var step: Phase { get { phase.flatMap(Phase.init) ?? .todo } set { phase = newValue.rawValue } }

        var stateIcon: NoteIcon? { icon.flatMap { NoteIcon(rawValue: $0) } }
        var symbol: String { stateIcon?.symbol ?? step.symbol }

        init(_ name: String, _ tint: Tint, _ step: Phase? = nil) { self.name = name; color = tint.rawValue; phase = step?.rawValue }
    }

    struct TagGroup: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        /// Si possono scegliere più tag insieme.
        var multiple = false
        var tags: [Label] = []
    }

    struct Card: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var title: String
        var state: UUID
        var tags: [UUID] = []
        /// Mezzogiorno del giorno scelto: così un cambio di fuso orario non lo sposta al giorno prima.
        var due: Date?
        /// Ora della scadenza, in minuti dalla mezzanotte. Senza, vale tutto il giorno.
        var time: Int?
        var notes = ""
        /// File dell'app, email e pagine web allegati.
        var links: [Link] = []
        /// Scelta a mano per il calendario di Apple. Senza, decide la regola generale.
        var calendar: Bool?
        /// Creata da una regola per le email e non ancora guardata.
        var review = false
        var icon: String?
        var iconColor: String?

        /// "9:30", se la scadenza ha un'ora.
        var clock: String? { time.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } }
        /// Scadenza con l'ora. Senza ora è l'inizio del giorno.
        var moment: Date? { due.flatMap { Calendar.current.date(bySettingHour: (time ?? 0) / 60, minute: (time ?? 0) % 60, second: 0, of: $0) } }

        var cardIcon: NoteIcon? { icon.flatMap { NoteIcon(rawValue: $0) } }

        init(_ title: String, state: UUID, tags: [UUID] = [], due: Date? = nil) { self.title = title; self.state = state; self.tags = tags; self.due = due }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            state = try c.decode(UUID.self, forKey: .state)
            tags = try c.decodeIfPresent([UUID].self, forKey: .tags) ?? []
            due = try c.decodeIfPresent(Date.self, forKey: .due)
            time = try c.decodeIfPresent(Int.self, forKey: .time)
            notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
            links = try c.decodeIfPresent([Link].self, forKey: .links) ?? []
            calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar)
            review = try c.decodeIfPresent(Bool.self, forKey: .review) ?? false
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            iconColor = try c.decodeIfPresent(String.self, forKey: .iconColor)
        }
    }

    enum Tint: String, CaseIterable, Sendable {
        case gray, red, orange, yellow, green, mint, blue, purple, pink, brown
        var label: String {
            switch self {
            case .gray: "Grigio"
            case .red: "Rosso"
            case .orange: "Arancione"
            case .yellow: "Giallo"
            case .green: "Verde"
            case .mint: "Menta"
            case .blue: "Blu"
            case .purple: "Viola"
            case .pink: "Rosa"
            case .brown: "Marrone"
            }
        }
    }

    /// Punto del lavoro a cui corrisponde uno stato: decide il simbolo e se l'attività conta come completata.
    enum Phase: String, CaseIterable, Sendable {
        case todo, doing, done
        var label: String { switch self { case .todo: "Da fare"; case .doing: "In corso"; case .done: "Completata" } }
        var symbol: String { switch self { case .todo: "circle"; case .doing: "circle.lefthalf.filled"; case .done: "checkmark.circle.fill" } }
    }

    static let standard = Board(
        states: [Label("Da fare", .gray, .todo), Label("In corso", .blue, .doing), Label("Fatto", .green, .done)],
        groups: [
            TagGroup(name: "Priorità", tags: [Label("Alta", .red), Label("Media", .yellow), Label("Bassa", .green)]),
            TagGroup(name: "Tipo", multiple: true, tags: [Label("Lavoro", .blue), Label("Personale", .purple), Label("Casa", .brown), Label("Studio", .orange)]),
            TagGroup(name: "Persona", multiple: true),
        ])

    init(states: [Label], groups: [TagGroup], cards: [Card] = []) { self.states = states; self.groups = groups; self.cards = cards }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        states = try c.decode([Label].self, forKey: .states)
        groups = try c.decodeIfPresent([TagGroup].self, forKey: .groups) ?? []
        cards = try c.decodeIfPresent([Card].self, forKey: .cards) ?? []
        if states.isEmpty { states = [Label("Da fare", .gray, .todo)] }
        // Un'attività senza il suo stato torna nella prima colonna invece di sparire.
        let known = Set(states.map(\.id))
        for i in cards.indices where !known.contains(cards[i].state) { cards[i].state = states[0].id }
    }

    // MARK: Lettura

    func card(_ id: UUID?) -> Card? { cards.first { $0.id == id } }
    func state(_ id: UUID?) -> Label? { states.first { $0.id == id } }
    func cards(in state: UUID) -> [Card] { cards.filter { $0.state == state } }
    func isDone(_ card: Card) -> Bool { state(card.state)?.step == .done }
    func isOverdue(_ card: Card, now: Date = .now) -> Bool {
        guard let due = card.due, !isDone(card) else { return false }
        return Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: now)
    }
    /// I tag dell'attività nell'ordine dei gruppi.
    func labels(_ card: Card) -> [Label] { groups.flatMap { $0.tags.filter { card.tags.contains($0.id) } } }
    func labels(_ card: Card, in group: UUID) -> [Label] { groups.first { $0.id == group }?.tags.filter { card.tags.contains($0.id) } ?? [] }

    var plainText: String { cards.map { card in ([card.title] + labels(card).map(\.name) + [card.notes] + card.links.map(\.title)).filter { !$0.isEmpty }.joined(separator: "\n") }.joined(separator: "\n") }

    /// Appena creata e mai modificata.
    var isUntouched: Bool {
        cards.isEmpty && states.map(\.name) == Self.standard.states.map(\.name)
            && groups.map(\.name) == Self.standard.groups.map(\.name) && groups.map { $0.tags.map(\.name) } == Self.standard.groups.map { $0.tags.map(\.name) }
    }

    var summary: String {
        if cards.isEmpty { return "Nessuna attività" }
        let open = states.filter { $0.step != .done }.compactMap { s -> String? in
            let n = cards(in: s.id).count
            return n == 0 ? nil : "\(n) \(s.name.lowercased())"
        }
        return open.isEmpty ? "Tutto completato" : open.joined(separator: ", ")
    }

    /// La bacheca come testo: una sezione per stato, una voce di checklist per attività. Serve a stampa, PDF, Markdown e condivisione.
    var paragraphs: [Paragraph] {
        states.flatMap { state -> [Paragraph] in
            let cards = cards(in: state.id)
            guard !cards.isEmpty else { return [] }
            return [Paragraph(.heading, state.name)] + cards.flatMap { card -> [Paragraph] in
                let details = (card.due.map { ["scadenza " + $0.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "it_IT"))) + (card.clock.map { " alle " + $0 } ?? "")] } ?? []) + labels(card).map(\.name)
                var p = Paragraph(.check, card.title + (details.isEmpty ? "" : " (\(details.joined(separator: ", ")))"))
                p.block.checked = state.step == .done
                return [p] + card.notes.split(separator: "\n").map { line in
                    var note = Paragraph(.body, String(line))
                    note.block.indent = 1
                    return note
                } + card.links.map { link in
                    var line = Paragraph(block: Block(kind: .body), runs: [Run(text: link.title, link: link.url)])
                    line.block.indent = 1
                    return line
                }
            }
        }
    }

    // MARK: Attività

    mutating func update(_ id: UUID, _ edit: (inout Card) -> Void) {
        if let i = cards.firstIndex(where: { $0.id == id }) { edit(&cards[i]) }
    }

    /// `before` è l'attività davanti a cui metterla; senza, va in fondo alla colonna.
    mutating func move(_ id: UUID, to state: UUID, before: UUID? = nil) {
        guard id != before, self.state(state) != nil, let i = cards.firstIndex(where: { $0.id == id }) else { return }
        // Già in fondo: riscriverla altrove cambierebbe la nota senza spostare nulla.
        if before == nil, cards[i].state == state, cards(in: state).last?.id == id { return }
        var card = cards.remove(at: i)
        card.state = state
        cards.insert(card, at: before.flatMap { b in cards.firstIndex { $0.id == b } } ?? cards.count)
    }

    mutating func toggle(_ tag: UUID, on id: UUID) {
        guard let group = groups.first(where: { $0.tags.contains { $0.id == tag } }) else { return }
        update(id) { card in
            if card.tags.contains(tag) { card.tags.removeAll { $0 == tag } } else {
                if !group.multiple { card.tags.removeAll { old in group.tags.contains { $0.id == old } } }
                card.tags.append(tag)
            }
        }
    }

    // MARK: Stati, tag e gruppi

    mutating func updateState(_ id: UUID, _ edit: (inout Label) -> Void) {
        if let i = states.firstIndex(where: { $0.id == id }) { edit(&states[i]) }
    }

    /// Elimina uno stato e passa le sue attività a un altro. L'ultimo stato non si può eliminare.
    mutating func removeState(_ id: UUID, movingTo other: UUID) {
        guard id != other, state(other) != nil else { return }
        for i in cards.indices where cards[i].state == id { cards[i].state = other }
        states.removeAll { $0.id == id }
    }

    mutating func moveState(_ id: UUID, by step: Int) {
        guard let i = states.firstIndex(where: { $0.id == id }), states.indices.contains(i + step) else { return }
        states.swapAt(i, i + step)
    }

    /// Mette lo stato davanti a un altro, o in fondo.
    mutating func moveState(_ id: UUID, before other: UUID?) {
        guard id != other, let i = states.firstIndex(where: { $0.id == id }) else { return }
        let state = states.remove(at: i)
        states.insert(state, at: states.firstIndex { $0.id == other } ?? states.count)
    }

    /// Il tag con questo nome, creato se non c'è ancora.
    mutating func tag(named name: String, in group: UUID) -> UUID? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let g = groups.firstIndex(where: { $0.id == group }) else { return nil }
        if let known = groups[g].tags.first(where: { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }) { return known.id }
        // Il primo colore meno usato nel gruppo.
        let used = Dictionary(grouping: groups[g].tags, by: \.tint).mapValues(\.count)
        let tint = Tint.allCases.dropFirst().min { used[$0, default: 0] < used[$1, default: 0] } ?? .gray
        let tag = Label(clean, tint)
        groups[g].tags.append(tag)
        return tag.id
    }

    mutating func updateTag(_ id: UUID, _ edit: (inout Label) -> Void) {
        for g in groups.indices { if let i = groups[g].tags.firstIndex(where: { $0.id == id }) { edit(&groups[g].tags[i]) } }
    }

    mutating func moveTag(_ id: UUID, by step: Int) {
        for g in groups.indices { if let i = groups[g].tags.firstIndex(where: { $0.id == id }), groups[g].tags.indices.contains(i + step) { groups[g].tags.swapAt(i, i + step); return } }
    }

    mutating func removeTag(_ id: UUID) {
        for g in groups.indices { groups[g].tags.removeAll { $0.id == id } }
        for i in cards.indices { cards[i].tags.removeAll { $0 == id } }
    }

    mutating func removeGroup(_ id: UUID) {
        groups.first { $0.id == id }?.tags.forEach { removeTag($0.id) }
        groups.removeAll { $0.id == id }
    }

    mutating func updateGroup(_ id: UUID, _ edit: (inout TagGroup) -> Void) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        edit(&groups[i])
        guard !groups[i].multiple else { return }
        // Tornando alla scelta singola resta il primo tag di ogni attività.
        let own = Set(groups[i].tags.map(\.id))
        for c in cards.indices {
            let keep = cards[c].tags.first(where: own.contains)
            cards[c].tags.removeAll { own.contains($0) && $0 != keep }
        }
    }
}

/// Come si guarda una bacheca. Non fa parte della nota: cambiare vista non la modifica.
struct BoardOptions: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable {
        case board, list, calendar
        var label: String { switch self { case .board: "Bacheca"; case .list: "Elenco"; case .calendar: "Calendario" } }
        var symbol: String { switch self { case .board: "rectangle.split.3x1"; case .list: "list.bullet"; case .calendar: "calendar" } }
    }
    enum Sort: Codable, Hashable { case manual, due, title, group(UUID) }

    var layout = Layout.board
    var sort = Sort.manual
    var hideDone = false
    /// Tag da mostrare. Dentro un gruppo ne basta uno, tra gruppi diversi servono tutti.
    var filter: Set<UUID> = []

    var isFiltering: Bool { hideDone || !filter.isEmpty }

    func cards(_ board: Board, search: String = "") -> [Board.Card] {
        let words = search.split(separator: " ")
        let wanted = board.groups.map { Set($0.tags.map(\.id)).intersection(filter) }.filter { !$0.isEmpty }
        let shown = board.cards.filter { card in
            if hideDone, board.isDone(card) { return false }
            guard wanted.allSatisfy({ !$0.isDisjoint(with: card.tags) }) else { return false }
            let text = ([card.title, card.notes] + card.links.map(\.title) + board.labels(card).map(\.name)).joined(separator: "\n")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
        // A parità di valore resta l'ordine manuale.
        func ordered(_ before: (Board.Card, Board.Card) -> Bool) -> [Board.Card] {
            shown.enumerated().sorted { before($0.element, $1.element) || (!before($1.element, $0.element) && $0.offset < $1.offset) }.map(\.element)
        }
        switch sort {
        case .manual: return shown
        case .due: return ordered { ($0.moment ?? .distantFuture) < ($1.moment ?? .distantFuture) }
        case .title: return ordered { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .group(let id):
            let order = board.groups.first { $0.id == id }?.tags.map(\.id) ?? []
            func rank(_ c: Board.Card) -> Int { order.firstIndex(where: c.tags.contains) ?? order.count }
            return ordered { rank($0) < rank($1) }
        }
    }
}
