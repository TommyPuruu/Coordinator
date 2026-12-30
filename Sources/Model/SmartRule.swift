import Foundation
import UniformTypeIdentifiers

/// Un filtro di una cartella smart: cosa guardare e quale condizione deve valere.
struct SmartFilter: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case tags, created, edited, checklists, attachments, folders, pinned, locked

        var label: String {
            switch self {
            case .tags: "Tag"
            case .created: "Data di creazione"
            case .edited: "Data di modifica"
            case .checklists: "Checklist"
            case .attachments: "Allegati"
            case .folders: "Cartelle"
            case .pinned: "Note fissate"
            case .locked: "Note protette"
            }
        }

        /// La prima voce è quella proposta quando si aggiunge il filtro.
        var options: [Option] {
            switch self {
            case .tags: [.anyTag, .allSelected, .anySelected, .noTag]
            case .created, .edited: [.today, .yesterday, .last24Hours, .last7Days, .last30Days, .older]
            case .checklists: [.anyChecklist, .unchecked, .completed, .noChecklist]
            case .attachments: [.anyFile, .media, .audio, .documents, .noFile]
            case .folders: [.inFolder, .outsideFolder]
            case .pinned, .locked: [.include, .exclude]
            }
        }
    }

    enum Option: String, Codable, Sendable {
        case anyTag, allSelected, anySelected, noTag
        case today, yesterday, last24Hours, last7Days, last30Days, older
        case anyChecklist, unchecked, completed, noChecklist
        case anyFile, media, audio, documents, noFile
        case inFolder, outsideFolder
        case include, exclude

        var label: String {
            switch self {
            case .anyTag: "Qualsiasi tag"
            case .allSelected: "Tutti i selezionati"
            case .anySelected: "Almeno uno dei selezionati"
            case .noTag: "Nessun tag"
            case .today: "Oggi"
            case .yesterday: "Ieri"
            case .last24Hours: "Ultime 24 ore"
            case .last7Days: "Ultimi 7 giorni"
            case .last30Days: "Ultimi 30 giorni"
            case .older: "Più di 30 giorni fa"
            case .anyChecklist: "Con una checklist"
            case .unchecked: "Con voci da completare"
            case .completed: "Con tutte le voci completate"
            case .noChecklist: "Senza checklist"
            case .anyFile: "Con allegati"
            case .media: "Con foto o video"
            case .audio: "Con audio"
            case .documents: "Con documenti"
            case .noFile: "Senza allegati"
            case .inFolder: "Nella cartella"
            case .outsideFolder: "Fuori dalla cartella"
            case .include: "Includi solo queste"
            case .exclude: "Escludi"
            }
        }
    }

    var kind: Kind = .tags
    var option: Option = .anyTag
    var tags: [String] = []
    var folder: UUID?
    /// Tag che si sta scrivendo, non ancora diventato un'etichetta.
    var draft = ""

    private enum CodingKeys: String, CodingKey { case kind, option, tags, folder }

    init(_ kind: Kind = .tags, _ option: Option? = nil, tags: [String] = []) {
        self.kind = kind
        self.option = option ?? kind.options[0]
        self.tags = tags
    }

    var needsTags: Bool { option == .allSelected || option == .anySelected }

    var isComplete: Bool {
        if needsTags { return !tags.isEmpty || !Self.parse(draft).isEmpty }
        return kind != .folders || folder != nil
    }

    static func parse(_ text: String) -> [String] { text.lowercased().split { " ,#".contains($0) }.map(String.init) }

    mutating func commitDraft() {
        for tag in Self.parse(draft) where !tags.contains(tag) { tags.append(tag) }
        draft = ""
    }

    /// `tags` evita di rileggere il testo quando chi chiama li conosce già.
    func matches(_ note: Note, now: Date, calendar: Calendar = .current, tags known: Set<String>? = nil) -> Bool {
        let date = kind == .created ? note.created : note.modified
        func within(_ days: Double) -> Bool { date >= now.addingTimeInterval(-days * 86_400) }
        func has(_ types: [UTType]) -> Bool {
            note.document.files.contains { file in
                guard let type = UTType(filenameExtension: (file as NSString).pathExtension) else { return false }
                return types.contains { type.conforms(to: $0) }
            }
        }
        var own: Set<String> { known ?? note.document.tags }
        var checks: [Paragraph] { note.document.paragraphs.filter { $0.block.kind == .check } }
        switch option {
        case .anyTag: return !own.isEmpty
        case .allSelected: return own.isSuperset(of: tags)
        case .anySelected: return !own.isDisjoint(with: tags)
        case .noTag: return own.isEmpty
        case .today: return calendar.isDate(date, inSameDayAs: now)
        case .yesterday: return calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        case .last24Hours: return within(1)
        case .last7Days: return within(7)
        case .last30Days: return within(30)
        case .older: return !within(30)
        case .anyChecklist: return !checks.isEmpty
        case .unchecked: return checks.contains { !$0.block.checked }
        case .completed: let all = checks; return !all.isEmpty && all.allSatisfy(\.block.checked)
        case .noChecklist: return checks.isEmpty
        case .anyFile: return !note.document.files.isEmpty
        case .media: return has([.image, .movie])
        case .audio: return has([.audio])
        case .documents: return note.document.files.contains { UTType(filenameExtension: ($0 as NSString).pathExtension).map { t in ![.image, .movie, .audio].contains { t.conforms(to: $0) } } ?? true }
        case .noFile: return note.document.files.isEmpty
        case .inFolder: return note.folder == folder
        case .outsideFolder: return note.folder != folder
        case .include: return kind == .pinned ? note.pinned : note.locked
        case .exclude: return kind == .pinned ? !note.pinned : !note.locked
        }
    }
}

struct SmartRule: Codable, Hashable, Sendable {
    /// Basta un filtro soddisfatto, invece di tutti.
    var any = false
    var filters = [SmartFilter()]

    init(any: Bool = false, _ filters: [SmartFilter] = [SmartFilter()]) {
        self.any = any
        self.filters = filters
    }

    private enum CodingKeys: String, CodingKey { case any, filters }
    private enum OldKeys: String, CodingKey { case tag, onlyChecklists, onlyAttachments, onlyPinned, editedWithinDays }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        any = try c.decodeIfPresent(Bool.self, forKey: .any) ?? false
        if let list = try c.decodeIfPresent([SmartFilter].self, forKey: .filters) { filters = list; return }
        // Regole salvate prima dei filtri componibili.
        let old = try decoder.container(keyedBy: OldKeys.self)
        filters = []
        let tags = SmartFilter.parse(try old.decodeIfPresent(String.self, forKey: .tag) ?? "")
        if !tags.isEmpty { filters.append(SmartFilter(.tags, .allSelected, tags: tags)) }
        if try old.decodeIfPresent(Bool.self, forKey: .onlyChecklists) == true { filters.append(SmartFilter(.checklists)) }
        if try old.decodeIfPresent(Bool.self, forKey: .onlyAttachments) == true { filters.append(SmartFilter(.attachments)) }
        if try old.decodeIfPresent(Bool.self, forKey: .onlyPinned) == true { filters.append(SmartFilter(.pinned)) }
        if let days = try old.decodeIfPresent(Int.self, forKey: .editedWithinDays) {
            filters.append(SmartFilter(.edited, days <= 1 ? .last24Hours : days <= 7 ? .last7Days : .last30Days))
        }
        if filters.isEmpty { filters = [SmartFilter()] }
    }

    var isComplete: Bool { !filters.isEmpty && filters.allSatisfy(\.isComplete) }

    func matches(_ note: Note, now: Date = .now, tags: Set<String>? = nil) -> Bool {
        any ? filters.contains { $0.matches(note, now: now, tags: tags) } : filters.allSatisfy { $0.matches(note, now: now, tags: tags) }
    }
}
