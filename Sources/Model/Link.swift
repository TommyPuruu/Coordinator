import Foundation

/// Collegamento a un altro file di Coordinator, a un'email di Mail o a una pagina web.
/// Il titolo è quello del momento in cui è stato creato: per i file dell'app si mostra quello attuale.
struct Link: Codable, Hashable, Identifiable, Sendable {
    var url: String
    var title: String
    var id: String { url }

    static let scheme = "coordinator"

    init(url: String, title: String) { self.url = url; self.title = title }
    init(_ note: Note) { url = Self.address(note.id); title = note.displayTitle }

    /// `card` porta a un'attività precisa di una bacheca.
    static func address(_ file: UUID, card: UUID? = nil) -> String { "\(scheme)://file/\(file.uuidString)" + (card.map { "?attivita=\($0.uuidString)" } ?? "") }

    /// File dell'app a cui porta l'indirizzo, con l'eventuale attività.
    static func target(_ url: String?) -> (file: UUID, card: UUID?)? {
        guard let url, url.lowercased().hasPrefix(scheme + "://file/"), let parts = URLComponents(string: url), let file = UUID(uuidString: String(parts.path.dropFirst())) else { return nil }
        return (file, parts.queryItems?.first { $0.name == "attivita" }?.value.flatMap(UUID.init))
    }

    var file: UUID? { Self.target(url)?.file }
    var isMail: Bool { Self.isMail(url) }
    static func isMail(_ url: String) -> Bool { url.lowercased().hasPrefix("message:") }
    /// File ed email si vedono come etichette con un'icona, gli altri come testo sottolineato.
    static func isChip(_ url: String?) -> Bool { url.map { isMail($0) || target($0) != nil } ?? false }

    /// Indirizzo che Mail apre: l'identificativo del messaggio tra parentesi angolari, codificato.
    static func mail(_ messageID: String, subject: String) -> Link {
        let clean = messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<> \n"))
        let code = clean.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? clean
        return Link(url: "message:%3C\(code)%3E", title: subject.isEmpty ? "Email senza oggetto" : subject)
    }

    /// Lo stesso collegamento nel linguaggio di Typst.
    var typst: String {
        let safe = title.replacing(#/[\\#$*_`<>@\[\]~=\/"']/#) { "\\" + $0.output }
        return "#link(\"\(url)\")[\(safe)]"
    }

    /// Nei testi Typst aggiorna i titoli dei file collegati.
    static func refreshed(typst text: String, title: (UUID) -> String?) -> String {
        guard text.contains(scheme + "://") else { return text }
        return text.replacing(#/#link\("(coordinator:\/\/file\/[^"]+)"\)\[((?:[^\[\]\\]|\\.)*)\]/#) { m in
            guard let id = target(String(m.1))?.file, let now = title(id) else { return String(m.0) }
            return Link(url: String(m.1), title: now).typst
        }
    }
}

extension NoteDocument {
    /// File dell'app collegati da questo documento.
    var linkedFiles: [UUID] {
        var out = paragraphs.flatMap { $0.runs.compactMap { Link.target($0.link)?.file } }
        out += board?.cards.flatMap { $0.links.compactMap(\.file) } ?? []
        for block in math?.blocks ?? [] where block.text.contains(Link.scheme + "://") {
            out += block.text.matches(of: #/coordinator:\/\/file\/[0-9A-Fa-f-]{36}/#).compactMap { Link.target(String($0.output))?.file }
        }
        return out
    }
}
