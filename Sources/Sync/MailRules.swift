import Foundation
import Observation

/// Quali email diventano attività, e dove.
struct MailRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var isOn = true
    /// Pezzi del nome o dell'indirizzo, separati da virgole: ne basta uno.
    var sender = ""
    /// Parole o frasi, separate da virgole.
    var words = ""
    var everyWord = false
    var board: UUID?
    /// Senza, la prima colonna.
    var state: UUID?
    var tags: [UUID] = []
    /// Le email arrivate prima si aggiungono solo a mano.
    var since = Date.now

    private static func pieces(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    var isComplete: Bool { board != nil && !(Self.pieces(sender).isEmpty && Self.pieces(words).isEmpty) }
    var hasSender: Bool { !Self.pieces(sender).isEmpty }

    func matchesSender(_ message: MailMessage) -> Bool {
        let wanted = Self.pieces(sender)
        return wanted.isEmpty || wanted.contains { message.sender.localizedStandardContains($0) }
    }

    /// Senza un mittente le parole si cercano solo nell'oggetto: leggere il testo di ogni email sarebbe lento.
    func matches(_ message: MailMessage) -> Bool {
        guard matchesSender(message), isComplete else { return false }
        let wanted = Self.pieces(words), text = message.subject + (hasSender ? "\n" + message.body : "")
        guard !wanted.isEmpty else { return true }
        return everyWord ? wanted.allSatisfy { text.localizedStandardContains($0) } : wanted.contains { text.localizedStandardContains($0) }
    }
}

/// Controlla le email nuove e crea le attività.
@MainActor @Observable
final class MailRules {
    private struct Stored: Codable { var rules: [MailRule]; var seen: [String] }
    struct Match: Identifiable { var message: MailMessage; var found: MailReader.Found; var isAdded: Bool; var id: String { message.id } }

    private let library: Library
    var rules: [MailRule] { didSet { if rules != oldValue { write() } } }
    private(set) var problem: String?
    private(set) var isRunning = false
    private(set) var last: Date?
    /// Email già valutate. Un'attività eliminata non torna.
    @ObservationIgnored private var seen: [String]
    private var url: URL { library.root.appending(path: "mail.json") }

    /// Sostituiti nei test.
    @ObservationIgnored var isAvailable: () -> Bool = { MailBridge.isRunning }
    @ObservationIgnored var recent: () async throws -> [MailMessage] = { try await MailBridge.recent() }
    @ObservationIgnored var body: (MailMessage) async throws -> String = { try await MailBridge.body($0) }

    init(library: Library) {
        self.library = library
        let stored = (try? Data(contentsOf: library.root.appending(path: "mail.json"))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        rules = stored?.rules ?? []
        seen = stored?.seen ?? []
    }

    private func write() {
        do { try JSONEncoder().encode(Stored(rules: rules, seen: seen)).write(to: url, options: .atomic) }
        catch { problem = "Impossibile salvare le regole: \(error.localizedDescription)" }
    }

    /// Guarda le email nuove. Mail deve essere aperta: l'app non la apre da sola.
    func run() async {
        let active = rules.filter { $0.isOn && $0.isComplete }
        guard !active.isEmpty, !isRunning, isAvailable() else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let known = Set(seen), fresh = try await recent().filter { !known.contains($0.id) }
            for message in fresh {
                let candidates = active.filter { message.date > $0.since && $0.matchesSender(message) && ($0.hasSender || $0.matches(message)) }
                if !candidates.isEmpty {
                    var full = message
                    full.body = try await body(message)
                    if let rule = candidates.first(where: { $0.matches(full) }) { add(full, by: rule) }
                }
                seen.append(message.id)
            }
            if !fresh.isEmpty {
                if seen.count > 3000 { seen.removeFirst(seen.count - 2000) }
                write()
            }
            problem = nil
            last = .now
        } catch { problem = error.localizedDescription }
    }

    /// Prova una regola sulle ultime email, senza creare nulla.
    func test(_ rule: MailRule) async -> [Match] {
        guard isAvailable() else { problem = "Apri Mail per provare la regola."; return [] }
        do {
            var out: [Match] = []
            for message in try await recent() where rule.matchesSender(message) && (rule.hasSender || rule.matches(message)) {
                var full = message
                full.body = try await body(message)
                if rule.matches(full) { out.append(Match(message: full, found: MailReader.read(full), isAdded: isAdded(full, to: rule.board))) }
            }
            problem = nil
            return out.sorted { $0.message.date > $1.message.date }
        } catch { problem = error.localizedDescription; return [] }
    }

    private func isAdded(_ message: MailMessage, to board: UUID?) -> Bool {
        library.note(board)?.document.board?.cards.contains { $0.links.contains { $0.url == message.link.url } } == true
    }

    /// Crea l'attività nella bacheca della regola, una volta sola per email.
    @discardableResult
    func add(_ message: MailMessage, by rule: MailRule) -> Bool {
        library.savePages()
        guard let note = library.note(rule.board), note.deleted == nil, !library.isSealed(note), var board = note.document.board, !isAdded(message, to: rule.board) else { return false }
        let found = MailReader.read(message), known = Set(board.groups.flatMap { $0.tags.map(\.id) })
        var card = Board.Card(found.title, state: board.state(rule.state)?.id ?? board.states[0].id, tags: rule.tags.filter(known.contains), due: found.due)
        card.time = found.time
        card.notes = found.details
        card.links = [message.link]
        card.review = true
        board.cards.append(card)
        var document = note.document
        document.board = board
        library.setDocument(document, for: note.id)
        return true
    }
}
