import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Collega la vista di testo di una nota ai comandi dell'interfaccia e all'archivio.
@MainActor @Observable
final class EditorController {
    let noteID: UUID
    let library: Library
    @ObservationIgnored private(set) var view: NoteTextView
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var lastSaved: NoteDocument

    private(set) var block = Block()
    private(set) var inline = Inline()
    private(set) var language: CodeLanguage?
    private(set) var hasSelection = false
    private(set) var file: String?
    var onFocus: () -> Void = {}
    let recorder = Recorder()

    init(noteID: UUID, library: Library, scale: CGFloat) {
        self.noteID = noteID
        self.library = library
        view = NoteTextView.make()
        lastSaved = library.note(noteID)?.document ?? NoteDocument()
        view.loadAttachment = { Attachments.make($0, data: library.fileData($0, in: noteID)) }
        view.storeFile = { library.addFile($0, named: $1, to: noteID) }
        view.openFile = { name in
            if let url = library.fileURL(name, in: noteID) { NSWorkspace.shared.open(url) }
            else { library.failure = "Rimuovi la protezione dalla nota per aprire «\(name)» in un'altra app." }
        }
        view.chooseIcon = { [weak self] in self?.showIcons(at: $0) }
        view.describe = { [weak library] in ChipLook($0, in: library) }
        view.chooseLink = { [weak self] in self?.showFiles(at: $0) }
        view.setScale(scale)
        view.load(lastSaved)
        view.onChange = { [weak self] in self?.scheduleSave() }
        view.onSelection = { [weak self] in self?.refresh() }
        view.onFocus = { [weak self] in self?.onFocus() }
        library.register { [weak self] in if self?.saving != nil { self?.save() }; return self != nil }
        refresh()
    }

    private func refresh() {
        if block != view.currentBlock { block = view.currentBlock }
        if inline != view.currentInline { inline = view.currentInline }
        if language != view.currentLanguage { language = view.currentLanguage }
        if file != view.currentFile { file = view.currentFile }
        let selected = view.selectedRange().length > 0
        if hasSelection != selected { hasSelection = selected }
    }

    private func showIcons(at rect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let picker = IconPicker(note: noteID, in: library)
        popover.contentViewController = NSHostingController(rootView: picker.themed())
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    private func showFiles(at rect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let picker = FilePicker(library: library, excluding: [noteID]) { [weak self, weak popover] link in
            popover?.close()
            self?.view.insertLink(link)
            self?.focus()
        }
        popover.contentViewController = NSHostingController(rootView: picker.themed())
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    /// Collega un altro file nel punto in cui si scrive.
    func chooseLinkedFile() { view.forgetLinkAnchor(); view.scrollRangeToVisible(view.selectedRange()); showFiles(at: view.caretRect()) }

    private func scheduleSave() {
        refresh()
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        saving?.cancel()
        saving = nil
        let document = view.document
        guard document != lastSaved else { return }
        lastSaved = document
        library.setDocument(document, for: noteID)
    }

    /// Riprende le modifiche fatte alla stessa nota in un'altra finestra.
    func sync(with document: NoteDocument) {
        guard saving == nil, document != lastSaved else { return }
        lastSaved = document
        view.load(document)
    }

    func toggle(_ path: WritableKeyPath<Inline, Bool>) {
        let value = !inline[keyPath: path]
        view.changeInline { $0[keyPath: path] = value }
    }

    func highlight(_ color: Highlight?) {
        if let color { UserDefaults.standard.set(color.rawValue, forKey: "highlight") }
        view.changeInline { $0.highlight = color }
    }

    /// Applica l'ultimo colore usato, oppure toglie l'evidenziatore.
    func toggleHighlight() {
        let last = Highlight(rawValue: UserDefaults.standard.string(forKey: "highlight") ?? "") ?? .orange
        highlight(inline.highlight == nil ? last : nil)
    }

    func align(_ align: Block.Align) { view.changeBlocks { $0.align = align } }
    func toggleQuote() {
        let value = !block.quote
        view.changeBlocks { $0.quote = value }
    }

    func focus() { view.window?.makeFirstResponder(view) }

    func find(_ action: NSTextFinder.Action) {
        // Il testo nelle sezioni chiuse non sarebbe trovato.
        view.setAllSections(collapsed: false)
        focus()
        let item = NSMenuItem()
        item.tag = action.rawValue
        view.performTextFinderAction(item)
    }

    func startRecording() {
        Task {
            if let problem = await recorder.start() { library.failure = problem }
        }
    }

    /// Chiude la registrazione in corso e la allega alla nota.
    func finishRecording() {
        guard let url = recorder.stop() else { return }
        view.insertFiles([url])
        try? FileManager.default.removeItem(at: url)
        save()
    }

    func chooseFiles(images: Bool = false) {
        let panel = NSOpenPanel()
        if images { panel.allowedContentTypes = [.image, .movie] }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Allega"
        if panel.runModal() == .OK { view.insertFiles(panel.urls) }
    }

    func editLink() {
        guard hasSelection else { NSSound.beep(); return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "https://"
        let alert = NSAlert()
        alert.messageText = "Aggiungi link"
        alert.informativeText = "Lascia il campo vuoto per rimuovere il link."
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Annulla")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespaces)
        if Link.isChip(value) { view.insertLink(Link(url: value, title: ChipLook(Link(url: value, title: (view.string as NSString).substring(with: view.selectedRange())), in: library).title)); return }
        view.setLink(value.isEmpty ? nil : value.contains(":") ? value : "https://" + value)
    }
}
