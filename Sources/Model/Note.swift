import Foundation

struct Note: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var folder: UUID?
    var created = Date()
    var modified = Date()
    var pinned = false
    var deleted: Date?
    var locked = false
    var title = ""
    var snippet = ""
    var document = NoteDocument()
    /// Contenuto cifrato delle note protette. Su disco `document` resta vuoto.
    var sealed: Data?
    /// Nome del simbolo scelto. Resta testo libero: un nome sconosciuto non deve impedire di leggere la nota.
    var icon: String?
    /// Nome del colore scelto per l'icona. Se manca, l'icona segue il tema.
    var iconColor: String?

    var displayTitle: String { title.isEmpty ? document.kind.newLabel : title }

    var noteIcon: NoteIcon? { icon.flatMap(NoteIcon.init) }

    mutating func refreshSummary() {
        (title, snippet) = document.titleAndSnippet
        if snippet.isEmpty, !document.files.isEmpty { snippet = "\(document.files.count) allegat\(document.files.count == 1 ? "o" : "i")" }
    }
}

struct Folder: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var parent: UUID?
    /// Presente solo nelle cartelle smart.
    var rule: SmartRule?
}
