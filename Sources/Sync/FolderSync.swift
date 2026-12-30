import CryptoKit
import Foundation
import Observation

/// Tiene uguali l'archivio di questo Mac e una copia in una cartella, per esempio di Google Drive: al resto pensa l'app di quel servizio.
/// Ogni nota con i suoi allegati è un pezzo solo. Si confrontano tre versioni: quella locale, quella nella cartella e l'ultima in cui coincidevano.
@MainActor @Observable
final class FolderSync {
    struct State: Codable, Equatable {
        /// Cartella dell'archivio condiviso e suo codice: se cambia, è un altro archivio.
        var folder: String
        var archive: UUID
        var base: [UUID: String] = [:]
        var index = Library.Index(folders: [], vault: nil)
    }
    struct Marker: Codable { var archive: UUID; var version = 1 }
    struct Failure: LocalizedError { var errorDescription: String? }

    nonisolated static let folderName = "Archivio Coordinator"
    nonisolated static let markerName = "coordinator-archivio.json"

    private let library: Library
    private(set) var state: State?
    private(set) var problem: String?
    private(set) var isRunning = false
    private(set) var last: Date?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var cache: [String: Stamp] = [:]
    private var url: URL { library.root.appending(path: "sync.json") }

    init(library: Library) {
        self.library = library
        state = (try? Data(contentsOf: library.root.appending(path: "sync.json"))).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    /// Cartelle di Google Drive presenti su questo Mac.
    nonisolated static var googleDrive: URL? {
        let cloud = URL.homeDirectory.appending(path: "Library/CloudStorage"), fm = FileManager.default
        guard let drive = (try? fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil))?.first(where: { $0.lastPathComponent.hasPrefix("GoogleDrive-") }) else { return nil }
        // La cartella dei propri file cambia nome con la lingua dell'account.
        return ["Il mio Drive", "My Drive"].map { drive.appending(path: $0) }.first { fm.fileExists(atPath: $0.path) } ?? drive
    }

    private func write() {
        do {
            if let state { try JSONEncoder().encode(state).write(to: url, options: .atomic) } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } catch { problem = "Impossibile salvare lo stato della sincronizzazione: \(error.localizedDescription)" }
    }

    /// Comincia a sincronizzare con una cartella. Se contiene già un archivio, i due si uniscono.
    func start(in chosen: URL) {
        let fm = FileManager.default
        let folder = fm.fileExists(atPath: chosen.appending(path: Self.markerName).path) ? chosen : chosen.appending(path: Self.folderName, directoryHint: .isDirectory)
        do {
            guard !library.root.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path), !folder.standardizedFileURL.path.hasPrefix(library.root.standardizedFileURL.path) else { throw Failure(errorDescription: "Scegli una cartella diversa da quella dell'archivio.") }
            let marker: Marker
            if let data = try? Data(contentsOf: folder.appending(path: Self.markerName)) { marker = try JSONDecoder().decode(Marker.self, from: data) } else {
                guard (try? fm.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") })?.isEmpty ?? true else { throw Failure(errorDescription: "In quella posizione c'è già una cartella «\(Self.folderName)» con altri file.") }
                marker = Marker(archive: UUID())
                try fm.createDirectory(at: folder.appending(path: "Notes"), withIntermediateDirectories: true)
                try JSONEncoder().encode(marker).write(to: folder.appending(path: Self.markerName), options: .atomic)
            }
            state = State(folder: folder.path, archive: marker.archive)
            problem = nil
            write()
            Task { await run() }
        } catch { problem = error.localizedDescription }
    }

    /// Smette di sincronizzare. Le due copie restano dove sono.
    func stop() { state = nil; problem = nil; last = nil; write() }

    func run() async {
        guard state != nil else { return }
        // Una richiesta arrivata a metà vale per il giro dopo.
        guard !isRunning else { again = true; return }
        isRunning = true
        repeat { again = false; await pass() } while again && state != nil
        isRunning = false
    }

    private func pass() async {
        guard var now = state else { return }
        library.savePages()
        Library.flush()
        do {
            let remote = URL(filePath: now.folder, directoryHint: .isDirectory), root = library.root
            let (plan, stamps) = try await Self.plan(root, remote, now, cache)
            cache = stamps
            guard state?.archive == now.archive else { return }
            if let index = plan.index { library.adopt(index) }
            now.index = plan.baseIndex
            now.base = plan.base
            for change in plan.changes {
                // Se nel frattempo la nota è cambiata qui, si decide al prossimo giro.
                library.savePages()
                Library.flush()
                guard Self.hash(noteAt: root, change.id) == change.local else {
                    again = true
                    if let conflict = change.keep { try? FileManager.default.removeItem(at: conflict.attachments) }
                    continue
                }
                // Anche la copia di un conflitto deve arrivare subito agli altri Mac.
                if let conflict = change.keep { library.keepCopy(conflict.note, attachments: conflict.attachments); again = true }
                switch change.kind {
                case .adopt(let data, let hash):
                    try library.adopt(data, attachments: remote.appending(path: "Files/\(change.id.uuidString)"))
                    now.base[change.id] = hash
                case .copy: break
                case .delete:
                    now.base[change.id] = nil
                    // Una nota che qui non era nel cestino ci passa, invece di sparire.
                    if library.note(change.id)?.deleted != nil { library.erase(change.id) } else { library.trash([change.id]) }
                }
            }
            if state != now { state = now; write() }
            problem = nil
            last = .now
        } catch { problem = error.localizedDescription }
    }

    // MARK: Confronto, fuori dal thread principale

    struct Stamp: Sendable { var size: Int; var date: Date; var hash: String }
    struct Conflict: Sendable { var note: Note; var attachments: URL }
    struct Change: Sendable {
        enum Kind: Sendable { case adopt(Data, hash: String), copy, delete }
        var id: UUID
        /// Com'era il file della nota qui quando si è deciso.
        var local: String?
        var kind: Kind
        /// Versione che perde un conflitto: resta come nota a parte.
        var keep: Conflict?
    }
    struct Plan: Sendable {
        var base: [UUID: String]
        var baseIndex: Library.Index
        /// Cartelle da usare qui, se sono cambiate.
        var index: Library.Index?
        var changes: [Change] = []
    }

    private nonisolated static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private nonisolated static func noteURL(_ root: URL, _ id: UUID) -> URL { root.appending(path: "Notes/\(id.uuidString).json") }
    private nonisolated static func filesURL(_ root: URL, _ id: UUID) -> URL { root.appending(path: "Files/\(id.uuidString)", directoryHint: .isDirectory) }
    nonisolated static func hash(noteAt root: URL, _ id: UUID) -> String? { (try? Data(contentsOf: noteURL(root, id))).map(digest) }

    /// I file non toccati dall'ultima volta non si rileggono.
    private struct Reader {
        var known: [String: Stamp]
        var used: [String: Stamp] = [:]
        mutating func hash(_ url: URL) throws -> String {
            let info = try FileManager.default.attributesOfItem(atPath: url.path), size = info[.size] as? Int ?? 0, date = info[.modificationDate] as? Date ?? .distantPast
            if let old = known[url.path], old.size == size, old.date == date { used[url.path] = old; return old.hash }
            let new = Stamp(size: size, date: date, hash: FolderSync.digest(try Data(contentsOf: url, options: .mappedIfSafe)))
            used[url.path] = new
            return new.hash
        }
        /// Impronta di una nota con i suoi allegati, e della sola nota.
        mutating func unit(_ root: URL, _ id: UUID) throws -> (all: String, note: String) {
            let note = try hash(FolderSync.noteURL(root, id)), dir = FolderSync.filesURL(root, id)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            // I nomi con gli accenti possono avere due scritture equivalenti.
            let parts = try names.map { $0.precomposedStringWithCanonicalMapping + ":" + (try hash(dir.appending(path: $0))) }
            return (parts.isEmpty ? note : FolderSync.digest(Data(([note] + parts).joined(separator: "\n").utf8)), note)
        }
        mutating func units(_ root: URL) throws -> [UUID: (all: String, note: String)] {
            var out: [UUID: (all: String, note: String)] = [:]
            for name in try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Notes").path) where name.hasSuffix(".json") {
                if let id = UUID(uuidString: String(name.dropLast(5))), id.uuidString + ".json" == name { out[id] = try unit(root, id) }
            }
            return out
        }
    }

    @concurrent private nonisolated static func plan(_ root: URL, _ remote: URL, _ state: State, _ cache: [String: Stamp]) async throws -> (Plan, [String: Stamp]) {
        guard let data = try? Data(contentsOf: remote.appending(path: markerName)), let marker = try? JSONDecoder().decode(Marker.self, from: data) else {
            throw Failure(errorDescription: "La cartella «\(remote.lastPathComponent)» non è raggiungibile. Le note restano su questo Mac e si sincronizzano appena torna.")
        }
        guard marker.archive == state.archive else { throw Failure(errorDescription: "Nella cartella c'è un archivio diverso da quello di prima. Sceglila di nuovo per unirli.") }
        var reader = Reader(known: cache)
        let mine = try reader.units(root), theirs = try reader.units(remote), base = state.base
        // Molte note mancanti insieme sono quasi sempre una cartella non ancora scaricata, non una scelta.
        let gone = base.keys.count { theirs[$0] == nil && mine[$0] != nil }
        guard gone <= 5 || gone * 2 <= base.count else { throw Failure(errorDescription: "Nella cartella mancano \(gone) note su \(base.count). Per sicurezza qui non è stato eliminato nulla: controlla che il servizio abbia finito di scaricare.") }
        guard !(mine.isEmpty && base.count > 3) else { throw Failure(errorDescription: "L'archivio di questo Mac risulta vuoto. Nella cartella non è stato eliminato nulla.") }

        let (index, baseIndex) = try merge(root, remote, state.index)
        var plan = Plan(base: base, baseIndex: baseIndex, index: index)
        for id in Set(mine.keys).union(theirs.keys).union(base.keys) {
            let l = mine[id], r = theirs[id], b = base[id]
            if l?.all == r?.all { plan.base[id] = l?.all; continue }
            if r?.all == b {
                // È cambiata solo qui.
                if l == nil { try erase(remote, id); plan.base[id] = nil } else { try push(root, remote, id); plan.base[id] = try reader.unit(remote, id).all }
            } else if l?.all == b {
                // È cambiata solo nella cartella.
                if let r { if let change = try adopt(remote, id, r.all, l?.note) { plan.changes.append(change) } } else { plan.changes.append(Change(id: id, local: l?.note, kind: .delete)) }
            } else if l == nil {
                if let r, let change = try adopt(remote, id, r.all, nil) { plan.changes.append(change) }
            } else if r == nil {
                try push(root, remote, id)
                plan.base[id] = try reader.unit(remote, id).all
            } else {
                // Cambiata da entrambe le parti: vince la più recente, l'altra resta come copia.
                guard let ours = read(root, id), let other = read(remote, id) else { continue }
                let same = ours.document == other.document && ours.sealed == other.sealed
                if ours.modified >= other.modified {
                    if !same { plan.changes.append(Change(id: id, local: l?.note, kind: .copy, keep: Conflict(note: other, attachments: try aside(filesURL(remote, id))))) }
                    try push(root, remote, id)
                    plan.base[id] = try reader.unit(remote, id).all
                } else if var change = try adopt(remote, id, r!.all, l?.note) {
                    if !same { change.keep = Conflict(note: ours, attachments: try aside(filesURL(root, id))) }
                    plan.changes.append(change)
                }
            }
        }
        return (plan, reader.used)
    }

    private nonisolated static func read(_ root: URL, _ id: UUID) -> Note? { (try? Data(contentsOf: noteURL(root, id))).flatMap { try? JSONDecoder().decode(Note.self, from: $0) } }

    /// Un file scritto a metà o di un'altra versione si lascia stare: arriverà completo.
    private nonisolated static func adopt(_ remote: URL, _ id: UUID, _ hash: String, _ local: String?) throws -> Change? {
        let data = try Data(contentsOf: noteURL(remote, id))
        guard let note = try? JSONDecoder().decode(Note.self, from: data), note.id == id else { return nil }
        return Change(id: id, local: local, kind: .adopt(data, hash: hash))
    }

    /// Allegati della versione che perde un conflitto, copiati prima che vengano sostituiti.
    private nonisolated static func aside(_ dir: URL) throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appending(path: "coordinator-conflitto-\(UUID().uuidString)", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.copyItem(at: dir, to: copy) }
        return copy
    }

    /// Prima gli allegati, poi la nota che li cita.
    private nonisolated static func push(_ root: URL, _ remote: URL, _ id: UUID) throws {
        try mirror(filesURL(root, id), filesURL(remote, id))
        try FileManager.default.createDirectory(at: remote.appending(path: "Notes"), withIntermediateDirectories: true)
        try Data(contentsOf: noteURL(root, id)).write(to: noteURL(remote, id), options: .atomic)
    }

    private nonisolated static func erase(_ root: URL, _ id: UUID) throws {
        try FileManager.default.removeItem(at: noteURL(root, id))
        try? FileManager.default.removeItem(at: filesURL(root, id))
    }

    /// Rende `to` uguale a `from`, copiando solo ciò che è diverso. I file in `keeping` non si eliminano.
    nonisolated static func mirror(_ from: URL, _ to: URL, keeping: Set<String> = []) throws {
        let fm = FileManager.default
        func names(_ dir: URL) -> Set<String> { Set(((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }) }
        let wanted = names(from), present = names(to)
        if !wanted.isEmpty { try fm.createDirectory(at: to, withIntermediateDirectories: true) }
        for name in wanted where !fm.contentsEqual(atPath: from.appending(path: name).path, andPath: to.appending(path: name).path) {
            try Data(contentsOf: from.appending(path: name), options: .mappedIfSafe).write(to: to.appending(path: name), options: .atomic)
        }
        for name in present.subtracting(wanted) where !keeping.contains(name) { try fm.removeItem(at: to.appending(path: name)) }
    }

    // MARK: Cartelle

    /// Unisce gli elenchi delle cartelle e scrive il risultato nella cartella condivisa.
    private nonisolated static func merge(_ root: URL, _ remote: URL, _ base: Library.Index) throws -> (index: Library.Index?, base: Library.Index) {
        func load(_ dir: URL) throws -> Library.Index? {
            let url = dir.appending(path: "library.json")
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try JSONDecoder().decode(Library.Index.self, from: Data(contentsOf: url))
        }
        let mine = try load(root) ?? Library.Index(folders: [], vault: nil), theirs = try load(remote)
        let result = try merged(mine, theirs, base)
        if result != theirs { try JSONEncoder().encode(result).write(to: remote.appending(path: "library.json"), options: .atomic) }
        return (result == mine ? nil : result, result)
    }

    nonisolated static func merged(_ mine: Library.Index, _ theirs: Library.Index?, _ base: Library.Index) throws -> Library.Index {
        guard let theirs, theirs != mine else { return mine }
        if let a = mine.vault, let b = theirs.vault, a != b { throw Failure(errorDescription: "Le note protette dei due archivi hanno password diverse. Togli la protezione da una delle due parti e riprova.") }
        func table(_ i: Library.Index) -> [UUID: Folder] { Dictionary(i.folders.map { ($0.id, $0) }) { a, _ in a } }
        let l = table(mine), r = table(theirs), b = table(base)
        var folders: [Folder] = []
        for id in mine.folders.map(\.id) + theirs.folders.map(\.id).filter({ l[$0] == nil }) {
            // Chi non l'ha toccata accetta la versione dell'altro, anche quando è un'eliminazione.
            if let folder = l[id] == b[id] ? r[id] : r[id] == b[id] ? l[id] : l[id] ?? r[id] { folders.append(folder) }
        }
        let known = Set(folders.map(\.id))
        for i in folders.indices { if let parent = folders[i].parent, !known.contains(parent) { folders[i].parent = nil } }
        return Library.Index(folders: folders, vault: mine.vault ?? theirs.vault)
    }
}
