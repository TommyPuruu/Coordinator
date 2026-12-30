import AppKit
import Observation

/// Una pagina che non è testo libero (bacheca o matematica): titolo, descrizione, annulla e salvataggio.
/// Ogni passo da annullare è una copia del documento.
@MainActor @Observable
class PageController {
    let noteID: UUID
    @ObservationIgnored let library: Library
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var undoStack: [NoteDocument] = []
    @ObservationIgnored private var redoStack: [NoteDocument] = []
    @ObservationIgnored private var typing: (key: String, time: Date)?
    @ObservationIgnored weak var window: NSWindow?
    private(set) var document: NoteDocument { didSet { documentChanged(from: oldValue) } }

    init(noteID: UUID, library: Library) {
        self.noteID = noteID
        self.library = library
        document = library.note(noteID)?.document ?? NoteDocument()
        library.register { [weak self] in self?.save(); return self != nil }
    }

    var isEditable: Bool { library.note(noteID)?.deleted == nil }

    /// A ogni modifica, da qualunque parte arrivi.
    func documentChanged(from old: NoteDocument) {}
    /// Dopo un annulla o una modifica da un'altra finestra: via i riferimenti a ciò che non c'è più.
    func forgetMissing() {}
    /// Prima di lasciare la pagina.
    func finish() { save() }

    // MARK: Titolo e descrizione

    var title: String {
        get { document.paragraphs.first?.text ?? "" }
        set {
            change("titolo") { d in
                if d.paragraphs.isEmpty { d.paragraphs = [Paragraph(.title, newValue)] } else { d.paragraphs[0] = Paragraph(.title, newValue) }
            }
        }
    }

    var details: String {
        get { document.paragraphs.dropFirst().map(\.text).joined(separator: "\n") }
        set {
            change("descrizione") { d in
                let lines = newValue.isEmpty ? [] : newValue.components(separatedBy: "\n")
                d.paragraphs = [d.paragraphs.first ?? Paragraph(.title, "")] + lines.map { Paragraph(.body, $0) }
            }
        }
    }

    // MARK: Modifiche

    /// `key` identifica il campo in cui si sta scrivendo: i caratteri scritti di seguito formano un unico passo da annullare.
    /// Con `undoable` falso la modifica non è un passo a sé (per esempio l'inquadratura di un grafico).
    func change(_ key: String? = nil, undoable: Bool = true, _ edit: (inout NoteDocument) -> Void) {
        guard isEditable else { return }
        var new = document
        edit(&new)
        guard new != document else { return }
        guard undoable else { document = new; scheduleSave(); return }
        let continues = key != nil && typing?.key == key && Date.now.timeIntervalSince(typing?.time ?? .distantPast) < 2
        if !continues {
            undoStack.append(document)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        redoStack = []
        typing = key.map { ($0, .now) }
        document = new
        scheduleSave()
    }

    var canUndo: Bool { !undoStack.isEmpty }
    func undo() { step(from: &undoStack, to: &redoStack) }
    func redo() { step(from: &redoStack, to: &undoStack) }

    private func step(from: inout [NoteDocument], to: inout [NoteDocument]) {
        guard isEditable, let state = from.popLast() else { return }
        to.append(document)
        typing = nil
        document = state
        forgetMissing()
        scheduleSave()
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        library.setDocument(document, for: noteID)
    }

    /// Riprende le modifiche fatte alla stessa pagina in un'altra finestra.
    func sync(with document: NoteDocument) {
        guard saving == nil, document != self.document, document.kind == self.document.kind else { return }
        self.document = document
        undoStack = []
        redoStack = []
        forgetMissing()
    }
}
