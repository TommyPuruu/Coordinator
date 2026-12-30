import CryptoKit
import Foundation
import Observation

/// Archivio su disco: `library.json` per le cartelle, un file per nota, gli allegati in `Files/<nota>/`.
@MainActor @Observable
final class Library {
    private(set) var notes: [Note] = [] { didSet { revision += 1 } }
    private(set) var folders: [Folder] = [] { didSet { revision += 1 } }
    /// Cambia a ogni modifica di note e cartelle: chi ricava elenchi e conteggi li rifà solo quando è diversa.
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private var tagCache: [UUID: (document: NoteDocument, tags: Set<String>)] = [:]
    /// Le note si scrivono qui, una alla volta e in ordine, senza fermare l'interfaccia.
    private nonisolated static let disk = DispatchQueue(label: "app.coordinator.archivio", qos: .utility)
    private(set) var vault: VaultHeader?
    private var key: SymmetricKey?
    /// Ultimo errore di lettura o scrittura, mostrato nella finestra principale.
    var failure: String?

    let root: URL
    struct Index: Codable, Equatable, Sendable { var folders: [Folder]; var vault: VaultHeader? }

    static let trashDays = 30

    static var defaultRoot: URL {
        if let path = ProcessInfo.processInfo.environment["COORDINATOR_DATA"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appending(path: "Coordinator", directoryHint: .isDirectory)
    }

    init(root: URL = Library.defaultRoot) {
        self.root = root
        load()
    }

    private var notesDir: URL { root.appending(path: "Notes", directoryHint: .isDirectory) }
    private func noteURL(_ id: UUID) -> URL { notesDir.appending(path: "\(id.uuidString).json") }
    private func filesDir(_ id: UUID) -> URL { root.appending(path: "Files/\(id.uuidString)", directoryHint: .isDirectory) }
    private var indexURL: URL { root.appending(path: "library.json") }

    // MARK: Lettura e scrittura

    private func load() {
        Self.flush()
        attempt("Impossibile aprire l'archivio") {
            try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: indexURL.path) {
                let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
                folders = index.folders
                vault = index.vault
            }
        }
        let urls = (try? FileManager.default.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil)) ?? []
        let read = Self.read(urls.filter { $0.pathExtension == "json" }), unreadable = read.count { $0 == nil }
        notes = read.compactMap(\.self)
        if unreadable > 0 { failure = (unreadable == 1 ? "Una nota non è leggibile." : "\(unreadable) note non sono leggibili.") + " I file sono ancora in \(notesDir.path)." }
        let limit = Date.now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        for note in notes where (note.deleted ?? .distantFuture) < limit { erase(note.id) }
    }

    /// Legge i file su più processori: con molte note l'apertura è circa cinque volte più rapida.
    private nonisolated static func read(_ urls: [URL]) -> [Note?] {
        var out = [Note?](repeating: nil, count: urls.count)
        out.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: urls.count) { i in
                slots[i] = (try? Data(contentsOf: urls[i])).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
            }
        }
        return out
    }

    /// Aspetta che le note siano sul disco: prima di uscire e prima di rileggere l'archivio.
    nonisolated static func flush() { disk.sync {} }

    /// Tag della nota. Si rileggono solo se il documento è cambiato.
    func tags(of note: Note) -> Set<String> {
        if let known = tagCache[note.id], known.document == note.document { return known.tags }
        let tags = note.document.tags
        tagCache[note.id] = (note.document, tags)
        return tags
    }

    private func attempt(_ message: String, _ work: () throws -> Void) {
        do { try work() } catch { failure = "\(message): \(error.localizedDescription)" }
    }

    private func saveIndex() {
        attempt("Impossibile salvare le cartelle") {
            try JSONEncoder().encode(Index(folders: folders, vault: vault)).write(to: indexURL, options: .atomic)
        }
        changed()
    }

    private func write(_ note: Note) {
        changed()
        let url = noteURL(note.id)
        Self.disk.async { [weak self] in
            do {
                var stored = note
                if note.locked { stored.document = NoteDocument(); stored.snippet = "" }
                try JSONEncoder().encode(stored).write(to: url, options: .atomic)
            } catch {
                let problem = "Impossibile salvare «\(note.displayTitle)»: \(error.localizedDescription)"
                Task { @MainActor in self?.failure = problem }
            }
        }
    }

    // MARK: Pagine aperte e sincronizzazione

    /// Chiamata dopo ogni modifica scritta su disco.
    @ObservationIgnored var changed: () -> Void = {}
    /// Pagine aperte con modifiche non ancora consegnate. Una pagina chiusa risponde falso e si toglie.
    @ObservationIgnored private var pages: [() -> Bool] = []
    func register(_ save: @escaping () -> Bool) { pages.append(save) }
    /// Fa consegnare alle pagine aperte ciò che stanno per salvare: da qui in poi l'archivio è completo.
    func savePages() { pages = pages.filter { $0() } }

    // MARK: Note

    func note(_ id: UUID?) -> Note? { id.flatMap { id in notes.first { $0.id == id } } }

    private func change(_ id: UUID, _ edit: (inout Note) -> Void) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        edit(&notes[i])
        write(notes[i])
    }

    @discardableResult
    func addNote(in folder: UUID? = nil, document: NoteDocument = NoteDocument()) -> UUID {
        var note = Note(folder: folder)
        note.document = document
        note.refreshSummary()
        notes.append(note)
        write(note)
        return note.id
    }

    func setDocument(_ document: NoteDocument, for id: UUID) {
        guard let current = note(id), current.document != document, !isSealed(current) else { return }
        change(id) { note in
            note.document = document
            note.modified = .now
            note.refreshSummary()
            seal(&note)
        }
    }

    func togglePin(_ ids: Set<UUID>) {
        let pin = notes.contains { ids.contains($0.id) && !$0.pinned }
        ids.forEach { change($0) { $0.pinned = pin } }
    }

    func setIcon(_ icon: NoteIcon?, for ids: Set<UUID>) { ids.forEach { change($0) { $0.icon = icon?.rawValue } } }
    func setIconColor(_ color: Theme?, for ids: Set<UUID>) { ids.forEach { change($0) { $0.iconColor = color?.rawValue } } }

    func move(_ ids: Set<UUID>, to folder: UUID?) {
        ids.forEach { change($0) { $0.folder = folder; $0.deleted = nil } }
    }

    func trash(_ ids: Set<UUID>) { ids.forEach { change($0) { $0.deleted = .now; $0.pinned = false } } }

    func restore(_ ids: Set<UUID>) {
        let known = Set(folders.map(\.id))
        ids.forEach { change($0) { note in
            note.deleted = nil
            if let folder = note.folder, !known.contains(folder) { note.folder = nil }
        } }
    }

    func erase(_ id: UUID) {
        notes.removeAll { $0.id == id }
        tagCache[id] = nil
        Self.flush()
        attempt("Impossibile eliminare la nota") { try FileManager.default.removeItem(at: noteURL(id)) }
        try? FileManager.default.removeItem(at: filesDir(id))
        UserDefaults.standard.removeObject(forKey: BoardController.key(id))
        changed()
    }

    // MARK: Versioni arrivate dalla cartella sincronizzata

    /// Prende la nota così com'è, senza cambiarne la data. Gli allegati ancora citati e non arrivati restano.
    func adopt(_ data: Data, attachments: URL) throws {
        var note = try JSONDecoder().decode(Note.self, from: data)
        Self.flush()
        try FolderSync.mirror(attachments, filesDir(note.id), keeping: note.locked ? [] : Set(note.document.files))
        try data.write(to: noteURL(note.id), options: .atomic)
        if note.locked, let key, let sealed = note.sealed, let plain = try? Vault.unseal(sealed, with: key), let document = try? JSONDecoder().decode(NoteDocument.self, from: plain) { note.document = document }
        if let i = notes.firstIndex(where: { $0.id == note.id }) { notes[i] = note } else { notes.append(note) }
        changed()
    }

    func adopt(_ index: Index) {
        folders = index.folders
        vault = index.vault
        saveIndex()
    }

    /// La versione che perde un conflitto diventa una nota a parte.
    func keepCopy(_ note: Note, attachments: URL) {
        var copy = note
        copy.id = UUID()
        copy.pinned = false
        copy.title = note.displayTitle + " (copia in conflitto)"
        if !note.locked {
            if copy.document.paragraphs.isEmpty { copy.document.paragraphs = [Paragraph(.title, copy.title)] } else { copy.document.paragraphs[0].runs.append(Run(text: " (copia in conflitto)")) }
            copy.refreshSummary()
        }
        if FileManager.default.fileExists(atPath: attachments.path) {
            attempt("Impossibile conservare gli allegati della copia") {
                try FileManager.default.createDirectory(at: root.appending(path: "Files"), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: attachments, to: filesDir(copy.id))
            }
        }
        // Una nota protetta resta cifrata: `write` non ne scrive mai il testo.
        if copy.locked, let key, let sealed = copy.sealed, let plain = try? Vault.unseal(sealed, with: key), let document = try? JSONDecoder().decode(NoteDocument.self, from: plain) { copy.document = document }
        notes.append(copy)
        write(copy)
    }

    func duplicate(_ id: UUID) -> UUID? {
        guard let source = note(id), !source.locked else { return nil }
        let copy = addNote(in: source.folder, document: source.document)
        setIcon(source.noteIcon, for: [copy])
        setIconColor(source.iconTheme, for: [copy])
        if FileManager.default.fileExists(atPath: filesDir(id).path) {
            attempt("Impossibile copiare gli allegati") { try FileManager.default.copyItem(at: filesDir(id), to: filesDir(copy)) }
        }
        return copy
    }

    // MARK: Cartelle

    @discardableResult
    func addFolder(_ name: String, parent: UUID? = nil, rule: SmartRule? = nil) -> UUID {
        let folder = Folder(name: name, parent: parent, rule: rule)
        folders.append(folder)
        saveIndex()
        return folder.id
    }

    func updateFolder(_ folder: Folder) {
        guard let i = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[i] = folder
        saveIndex()
    }

    func descendants(of id: UUID) -> Set<UUID> {
        folders.filter { $0.parent == id }.reduce(into: [id]) { $0.formUnion(descendants(of: $1.id)) }
    }

    func moveFolder(_ id: UUID, into parent: UUID?) {
        guard var folder = folders.first(where: { $0.id == id }) else { return }
        if let parent {
            guard !descendants(of: id).contains(parent), folders.first(where: { $0.id == parent })?.rule == nil else { return }
        }
        folder.parent = parent
        updateFolder(folder)
    }

    /// Elimina la cartella e le sottocartelle. Le note finiscono in Eliminate di recente.
    func deleteFolder(_ id: UUID) {
        let doomed = descendants(of: id)
        trash(Set(notes.filter { $0.deleted == nil && $0.folder.map(doomed.contains) == true }.map(\.id)))
        folders.removeAll { doomed.contains($0.id) }
        saveIndex()
    }

    // MARK: Allegati

    func addFile(_ data: Data, named name: String, to id: UUID) -> String? {
        guard let note = note(id) else { return nil }
        let dir = filesDir(id)
        let clean = name.replacingOccurrences(of: "/", with: "-")
        let candidate = freeName(clean, in: dir)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var payload = data
            if note.locked {
                guard let key else { return nil }
                payload = try Vault.seal(data, with: key)
            }
            try payload.write(to: dir.appending(path: candidate), options: .atomic)
            return candidate
        } catch {
            failure = "Impossibile salvare l'allegato: \(error.localizedDescription)"
            return nil
        }
    }

    private func freeName(_ clean: String, in dir: URL) -> String {
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var candidate = clean, n = 2
        while FileManager.default.fileExists(atPath: dir.appending(path: candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            n += 1
        }
        return candidate
    }

    /// Cambia il nome del file e dei suoi riferimenti nella nota. L'estensione resta la stessa.
    func renameFile(_ name: String, to title: String, in id: UUID) {
        guard let note = note(id), !isSealed(note) else { return }
        let ext = (name as NSString).pathExtension, dir = filesDir(id)
        let clean = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let wanted = ext.isEmpty ? clean : "\(clean).\(ext)"
        guard !clean.isEmpty, wanted != name else { return }
        let new = freeName(wanted, in: dir)
        do { try FileManager.default.moveItem(at: dir.appending(path: name), to: dir.appending(path: new)) }
        catch { failure = "Impossibile rinominare l'allegato: \(error.localizedDescription)"; return }
        var document = note.document
        for i in document.paragraphs.indices {
            for j in document.paragraphs[i].runs.indices where document.paragraphs[i].runs[j].file == name { document.paragraphs[i].runs[j].file = new }
        }
        setDocument(document, for: id)
    }

    func fileData(_ name: String, in id: UUID) -> Data? {
        guard let note = note(id), let data = try? Data(contentsOf: filesDir(id).appending(path: name)) else { return nil }
        guard note.locked else { return data }
        return key.flatMap { try? Vault.unseal(data, with: $0) }
    }

    /// Percorso leggibile da altre app: assente per le note protette, che su disco sono cifrate.
    func fileURL(_ name: String, in id: UUID) -> URL? {
        guard let note = note(id), !note.locked else { return nil }
        return filesDir(id).appending(path: name)
    }

    // MARK: Note protette

    var isUnlocked: Bool { key != nil }
    func isSealed(_ note: Note) -> Bool { note.locked && key == nil }

    private func seal(_ note: inout Note) {
        guard note.locked, let key else { return }
        note.snippet = ""
        do { note.sealed = try Vault.seal(JSONEncoder().encode(note.document), with: key) }
        catch { failure = "Impossibile cifrare la nota: \(error.localizedDescription)" }
    }

    func createPassword(_ password: String) {
        guard vault == nil else { return }
        attempt("Impossibile creare la password") {
            let (header, newKey) = try Vault.create(password: password)
            vault = header
            key = newKey
        }
        saveIndex()
    }

    func unlock(password: String) -> Bool {
        guard let vault, let opened = Vault.open(vault, password: password) else { return false }
        key = opened
        var all = notes
        for i in all.indices where all[i].locked {
            if let sealed = all[i].sealed, let data = try? Vault.unseal(sealed, with: opened),
               let document = try? JSONDecoder().decode(NoteDocument.self, from: data) {
                all[i].document = document
            }
        }
        notes = all
        return true
    }

    func lockAll() {
        key = nil
        var all = notes
        for i in all.indices where all[i].locked { all[i].document = NoteDocument(); tagCache[all[i].id] = nil }
        notes = all
    }

    func setLocked(_ locked: Bool, for id: UUID) {
        guard let key, let current = note(id), current.locked != locked else { return }
        do {
            // Prima si preparano tutti i dati, poi si scrive: un errore non lascia file a metà.
            let dir = filesDir(id)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let converted = try names.map { name in
                let url = dir.appending(path: name)
                let data = try Data(contentsOf: url)
                return (url, locked ? try Vault.seal(data, with: key) : try Vault.unseal(data, with: key))
            }
            for (url, data) in converted { try data.write(to: url, options: .atomic) }
        } catch {
            failure = "Impossibile \(locked ? "proteggere" : "sbloccare") gli allegati: \(error.localizedDescription)"
            return
        }
        change(id) { note in
            note.locked = locked
            if locked { seal(&note) } else { note.sealed = nil; note.refreshSummary() }
        }
    }
}
