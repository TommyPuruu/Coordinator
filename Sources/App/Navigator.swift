import AppKit
import Observation

enum Place: Hashable {
    case all, folder(UUID), trash
    /// Uno o più tag insieme. Vuoto significa tutte le note con un tag.
    case tags(Set<String>)
}
enum SortOrder: String, CaseIterable { case modified, created, title
    var label: String { switch self { case .modified: "Data di modifica"; case .created: "Data di creazione"; case .title: "Titolo" } }
}
enum ListMode: String { case list, gallery }

enum SearchToken: String, CaseIterable, Identifiable {
    case checklists, boards, math, attachments, images, tags, locked
    var id: Self { self }
    var label: String {
        switch self {
        case .checklists: "Note con checklist"
        case .boards: "Bacheche"
        case .math: "Pagine matematiche"
        case .attachments: "Note con allegati"
        case .images: "Note con immagini"
        case .tags: "Note con tag"
        case .locked: "Note protette"
        }
    }
    var icon: String {
        switch self {
        case .checklists: "checklist"
        case .boards: FileKind.board.symbol
        case .math: FileKind.math.symbol
        case .attachments: "paperclip"
        case .images: "photo"
        case .tags: "number"
        case .locked: "lock"
        }
    }
    @MainActor func matches(_ note: Note, tags: Set<String>? = nil) -> Bool {
        switch self {
        case .checklists: note.document.hasChecklist
        case .boards: note.document.kind == .board
        case .math: note.document.kind == .math
        case .attachments: !note.document.files.isEmpty
        case .images: note.document.files.contains(where: Attachments.isImage)
        case .tags: !(tags ?? note.document.tags).isEmpty
        case .locked: note.locked
        }
    }
}
enum SearchScope { case place, all }
struct AttachmentItem: Identifiable { var note: Note; var file: String; var id: String { "\(note.id)/\(file)" } }

/// Tipi di file che si possono creare.
enum FileKind: CaseIterable {
    case note, board, math
    var label: String { switch self { case .note: "Nota"; case .board: "Bacheca"; case .math: "Pagina matematica" } }
    var newLabel: String { "Nuov\(self == .note ? "a nota" : self == .board ? "a bacheca" : "a pagina matematica")" }
    var symbol: String { switch self { case .note: "note.text"; case .board: "rectangle.split.3x1"; case .math: "function" } }
    var keys: String { switch self { case .note: "⌘N"; case .board: "⌥⌘N"; case .math: "⌃⌘N" } }
}

struct NoteGroup: Identifiable { var id: String; var notes: [Note] }

enum Dialog: Identifiable {
    case newFolder(parent: UUID?), newSmart, edit(Folder), password(create: Bool, note: UUID?), eraseNotes(Set<UUID>), deleteFolder(Folder), renameFile(String, note: UUID)
    var id: String { "\(self)" }
}

/// Stato della finestra principale: dove ci si trova, cosa è selezionato, come è ordinato.
@MainActor @Observable
final class Navigator {
    let library: Library
    var place: Place? = .all { didSet { if place != oldValue { selection = []; search = ""; tokens = []; scope = .place; showAttachments = false; selectFirst() } } }
    var selection: Set<UUID> = [] { didSet { if selection != oldValue { discardBlank(oldValue.subtracting(selection)) } } }
    var search = ""
    var tokens: [SearchToken] = []
    var scope = SearchScope.place
    /// Con più tag selezionati: basta averne uno, invece di averli tutti.
    var anyTag = false { didSet { if anyTag != oldValue { selection = []; selectFirst() } } }
    var showAttachments = false
    /// Cambia valore per portare il cursore nel campo di ricerca.
    var searchRequest = 0
    var isSearching: Bool { !search.isEmpty || !tokens.isEmpty }
    var dialog: Dialog?
    /// Editor della finestra attiva, destinatario dei comandi di menu.
    var editor: EditorController? { didSet { if editor != nil { page = nil } } }
    /// Bacheca o pagina matematica della finestra attiva. Con l'editor si escludono.
    var page: PageController? { didSet { if page != nil { editor = nil } } }
    var board: BoardController? { page as? BoardController }
    var math: MathController? { page as? MathController }
    var activeID: UUID? { editor?.noteID ?? page?.noteID }
    func saveActive() { editor?.save(); page?.finish() }

    var sort: SortOrder { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "sort") } }
    var mode: ListMode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") } }
    var groupByDate: Bool { didSet { UserDefaults.standard.set(groupByDate, forKey: "groupByDate") } }
    var showCounts: Bool { didSet { UserDefaults.standard.set(showCounts, forKey: "showCounts") } }
    var scale: Double { didSet { UserDefaults.standard.set(scale, forKey: "scale"); editor?.view.setScale(scale) } }

    init(library: Library) {
        self.library = library
        let d = UserDefaults.standard
        sort = SortOrder(rawValue: d.string(forKey: "sort") ?? "") ?? .modified
        mode = ListMode(rawValue: d.string(forKey: "mode") ?? "") ?? .list
        groupByDate = d.object(forKey: "groupByDate") as? Bool ?? true
        showCounts = d.object(forKey: "showCounts") as? Bool ?? true
        scale = d.object(forKey: "scale") as? Double ?? 1
        selectFirst()
    }

    private func selectFirst() { selection = Set(groups.first?.notes.first.map { [$0.id] } ?? []) }

    var current: Note? { selection.count == 1 ? library.note(selection.first) : nil }
    /// Nota su cui agiscono i menu: quella della finestra attiva, che può non essere la selezione dell'elenco.
    var commandNote: Note? { library.note(activeID) ?? current }
    var commandTargets: Set<UUID> {
        if let id = activeID, !selection.contains(id) { return [id] }
        return selection
    }
    var folder: Folder? { if case .folder(let id) = place { library.folders.first { $0.id == id } } else { nil } }
    /// Cartella in cui creare una nota: le cartelle smart non contengono note proprie.
    private var targetFolder: UUID? { folder?.rule == nil ? folder?.id : nil }

    var placeTitle: String {
        switch place {
        case .all, nil: "Tutte le note"
        case .folder: folder?.name ?? "Cartella"
        case .tags(let tags): tags.count == 1 ? "#" + tags.first! : tags.isEmpty ? "Tag" : "\(tags.count) tag"
        case .trash: "Eliminate di recente"
        }
    }

    func notes(in place: Place) -> [Note] {
        var rule: SmartRule?
        if case .folder(let id) = place { rule = library.folders.first { $0.id == id }?.rule }
        let now = Date.now
        return library.notes.filter { note in
            if place == .trash { return note.deleted != nil }
            guard note.deleted == nil else { return false }
            switch place {
            case .all, .trash: return true
            case .tags(let tags):
                let own = library.tags(of: note)
                return tags.isEmpty ? !own.isEmpty : anyTag ? !own.isDisjoint(with: tags) : tags.isSubset(of: own)
            case .folder(let id):
                return rule?.matches(note, now: now, tags: library.tags(of: note)) ?? (note.folder == id)
            }
        }
    }

    // MARK: Dati ricavati

    /// Tag, conteggi e note recenti: si ricavano in un solo passaggio e si rifanno solo se l'archivio cambia.
    private struct Overview { var tags: [String] = []; var counts: [Place: Int] = [:]; var recent: [Note] = [] }
    /// Le regole con una data e i gruppi dipendono anche dall'ora: un minuto di ritardo è accettabile.
    private struct Stamp: Hashable { var revision: Int; var minute: Int }
    private struct ListKey: Hashable { var stamp: Stamp; var place: Place?; var search: String; var tokens: [SearchToken]; var scope: SearchScope; var anyTag: Bool; var sort: SortOrder; var byDate: Bool }
    @ObservationIgnored private var overviewCache: (stamp: Stamp, value: Overview)?
    @ObservationIgnored private var listCache: (key: ListKey, visible: [Note], groups: [NoteGroup])?
    /// Testi già preparati per il confronto. Esistono solo mentre si cerca.
    @ObservationIgnored private var searchTexts: [UUID: (note: NoteDocument, title: String, text: [UInt8])] = [:]

    private var stamp: Stamp {
        // Leggere le note e le cartelle, anche quando il risultato è già pronto, tiene la vista aggiornata.
        _ = library.notes
        _ = library.folders
        return Stamp(revision: library.revision, minute: Int(Date.now.timeIntervalSinceReferenceDate / 60))
    }

    private var overview: Overview {
        let stamp = stamp
        if let overviewCache, overviewCache.stamp == stamp { return overviewCache.value }
        var out = Overview(), tags = Set<String>(), all = 0, trash = 0, plain: [UUID: Int] = [:], smart: [UUID: Int] = [:]
        let rules = library.folders.compactMap { folder in folder.rule.map { (folder.id, $0) } }, now = Date.now
        for note in library.notes {
            guard note.deleted == nil else { trash += 1; continue }
            all += 1
            if let folder = note.folder { plain[folder, default: 0] += 1 }
            let own = library.tags(of: note)
            tags.formUnion(own)
            for (id, rule) in rules where rule.matches(note, now: now, tags: own) { smart[id, default: 0] += 1 }
            // Le dieci più recenti, senza ordinare tutto l'archivio.
            if out.recent.count < 10 || note.modified > out.recent.last!.modified {
                out.recent.insert(note, at: out.recent.firstIndex { $0.modified < note.modified } ?? out.recent.count)
                if out.recent.count > 10 { out.recent.removeLast() }
            }
        }
        out.tags = tags.sorted()
        out.counts = [.all: all, .trash: trash]
        for folder in library.folders { out.counts[.folder(folder.id)] = (folder.rule == nil ? plain : smart)[folder.id] ?? 0 }
        overviewCache = (stamp, out)
        return out
    }

    /// Quante note ci sono nella cartella o nella sezione della barra laterale.
    func count(_ place: Place) -> Int { overview.counts[place] ?? 0 }

    var tags: [String] { overview.tags }

    var selectedTags: Set<String>? { if case .tags(let tags) = place { tags } else { nil } }

    /// Un clic aggiunge il tag al filtro, il successivo lo toglie. Tolto l'ultimo si torna a tutte le note.
    func toggleTag(_ tag: String) {
        let now = (selectedTags ?? []).intersection(tags).symmetricDifference([tag])
        place = now.isEmpty ? .all : .tags(now)
    }

    var recent: [Note] { overview.recent }

    func show(_ id: UUID) {
        if !visible.contains(where: { $0.id == id }) { if place != .trash || library.note(id)?.deleted == nil { place = .all }; search = ""; tokens = [] }
        showAttachments = false
        selection = [id]
    }

    // MARK: Collegamenti

    /// Apre una finestra: la assegna la prima vista che compare, perché solo le viste possono farlo.
    @ObservationIgnored var openWindow: (_ note: UUID?) -> Void = { _ in }
    /// Note la cui finestra sta sempre sopra le altre.
    var floating: Set<UUID> = []
    /// Attività da mostrare appena la sua bacheca si apre.
    @ObservationIgnored var pendingCard: UUID?

    /// Apre un collegamento. Un file va nella finestra principale, a meno che non si parta da una finestra con una sola nota.
    func open(_ link: Link, newWindow: Bool = false) {
        guard let target = Link.target(link.url) else {
            guard let url = URL(string: link.url) else { return }
            // Un nostro indirizzo incompleto riaprirebbe l'app all'infinito.
            if url.scheme?.lowercased() == Link.scheme { library.failure = "Il collegamento non è valido." } else { NSWorkspace.shared.open(url) }
            return
        }
        guard let note = library.note(target.file) else { library.failure = "Il file collegato non esiste più."; return }
        saveActive()
        if let card = target.card, board?.noteID == note.id { board?.reveal(card) } else { pendingCard = target.card }
        if newWindow || NSApp.keyWindow?.isNoteWindow == true, note.deleted == nil { openWindow(note.id); return }
        openWindow(nil)
        if note.deleted != nil { place = .trash }
        show(note.id)
    }

    func date(_ note: Note) -> Date { sort == .created ? note.created : note.modified }

    var visible: [Note] { list.visible }
    var groups: [NoteGroup] { list.groups }

    private var list: (visible: [Note], groups: [NoteGroup]) {
        let key = ListKey(stamp: stamp, place: place, search: search, tokens: tokens, scope: scope, anyTag: anyTag, sort: sort, byDate: groupByDate)
        if let listCache, listCache.key == key { return (listCache.visible, listCache.groups) }
        let visible = filtered(), groups = grouped(visible)
        listCache = (key, visible, groups)
        return (visible, groups)
    }

    /// Maiuscole e accenti non contano, come nella ricerca di sistema.
    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current) }

    private func searchText(_ note: Note) -> [UInt8] {
        if let known = searchTexts[note.id], known.title == note.title, known.note == note.document { return known.text }
        let text = Array(Self.plain(note.title + "\n" + note.document.plainText).utf8)
        searchTexts[note.id] = (note.document, note.title, text)
        return text
    }

    private func filtered() -> [Note] {
        let words = search.split(separator: " ").map { Array(Self.plain(String($0)).utf8) }
        if words.isEmpty { searchTexts = [:] }
        return notes(in: isSearching && scope == .all ? .all : place ?? .all).filter { note in
            guard tokens.allSatisfy({ $0.matches(note, tags: library.tags(of: note)) }) else { return false }
            guard !words.isEmpty else { return true }
            let text = searchText(note)
            return words.allSatisfy { memmem(text, text.count, $0, $0.count) != nil }
        }.sorted { a, b in
            switch sort {
            case .title: a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
            default: date(a) > date(b)
            }
        }
    }

    var attachments: [AttachmentItem] {
        visible.filter { !library.isSealed($0) }.flatMap { note in note.document.files.map { AttachmentItem(note: note, file: $0) } }
    }

    private func grouped(_ notes: [Note]) -> [NoteGroup] {
        guard place != .trash else { return notes.isEmpty ? [] : [NoteGroup(id: "", notes: notes)] }
        var out: [NoteGroup] = [], periods = Periods()
        let pinned = notes.filter(\.pinned)
        if !pinned.isEmpty { out.append(NoteGroup(id: "Fissate", notes: pinned)) }
        for note in notes where !note.pinned {
            let name = groupByDate && sort != .title ? periods.name(date(note)) : (pinned.isEmpty ? "" : "Altre note")
            if out.last?.id == name { out[out.count - 1].notes.append(note) } else { out.append(NoteGroup(id: name, notes: [note])) }
        }
        return out
    }

    /// Una nota dopo l'altra cade quasi sempre nello stesso periodo: il calendario si consulta solo quando si passa al successivo.
    private struct Periods {
        private var last: (day: DateInterval, name: String)?
        private let calendar = Calendar.current, now = Date.now
        mutating func name(_ date: Date) -> String {
            if let last, last.day.start <= date, date < last.day.end { return last.name }
            let name = Navigator.period(date, now: now, calendar: calendar)
            // Oltre i 30 giorni il nome vale per tutto il mese, prima solo per quel giorno.
            let old = now.timeIntervalSince(date) > 32 * 86_400
            if var span = calendar.dateInterval(of: old ? .month : .day, for: date) {
                let limit = now.addingTimeInterval(-32 * 86_400)
                if old, span.end > limit { span.end = max(span.start, limit) }
                last = (span, name)
            }
            return name
        }
    }

    nonisolated static func period(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) || date > now { return "Oggi" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Ieri" }
        if days <= 7 { return "Ultimi 7 giorni" }
        if days <= 30 { return "Ultimi 30 giorni" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let text = date.formatted(sameYear ? .dateTime.month(.wide).locale(Locale(identifier: "it")) : .dateTime.year())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Azioni

    /// Una nota nuova rimasta vuota non va conservata.
    private func discardBlank(_ ids: Set<UUID>) {
        for id in ids {
            if activeID == id { saveActive() }
            if let note = library.note(id), !note.locked, note.deleted == nil, note.document.isBlank { library.erase(id) }
        }
    }

    func newNote(_ kind: FileKind = .note) {
        if place == .trash { place = .all }
        search = ""
        tokens = []
        showAttachments = false
        var document = NoteDocument(board: kind == .board ? .standard : nil, math: kind == .math ? MathPage() : nil)
        if case .tags(let tags) = place, !tags.isEmpty { document.paragraphs.append(Paragraph(.body, tags.sorted().map { "#" + $0 }.joined(separator: " "))) }
        selection = [library.addNote(in: targetFolder, document: document)]
    }

    func trashSelection() { remove(selection) }

    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if ids.allSatisfy({ library.note($0)?.deleted != nil }) { dialog = .eraseNotes(ids); return }
        saveActive()
        if !selection.isDisjoint(with: ids) {
            let list = groups.flatMap(\.notes).map(\.id)
            let index = list.firstIndex(where: ids.contains) ?? 0
            let rest = list.filter { !ids.contains($0) }
            selection = rest.isEmpty ? [] : [rest[min(index, rest.count - 1)]]
        }
        library.trash(ids.filter { library.note($0) != nil })
    }

    func duplicate(_ id: UUID) {
        saveActive()
        if let copy = library.duplicate(id) { selection = [copy] }
    }

    func toggleLock(_ id: UUID) {
        guard let note = library.note(id) else { return }
        saveActive()
        if library.vault == nil { dialog = .password(create: true, note: id) }
        else if !library.isUnlocked { dialog = .password(create: false, note: note.locked ? nil : id) }
        else { library.setLocked(!note.locked, for: id) }
    }

    func importFiles() {
        if let id = Export.importFiles(into: targetFolder, library) {
            if place == .trash { place = .all }
            selection = [id]
        }
    }

    func zoom(_ delta: Double) { scale = min(2, max(0.7, scale + delta)) }
}
