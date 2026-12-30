import SwiftUI

struct EditorPane: View {
    let note: Note
    @State private var open = OpenPage<EditorController>()

    var body: some View {
        ZStack { EditorPage(note: note, open: open).id(note.id) }
            .toolbar {
                if note.deleted == nil {
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItemGroup { WritingTools(open: open) }
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItemGroup { NoteTools(open: open) }
                }
            }
    }
}

private struct WritingTools: View {
    let open: OpenPage<EditorController>
    @State private var showFormat = false
    private var controller: EditorController? { open.controller }

    var body: some View {
        Button("Formato", systemImage: "textformat") { showFormat.toggle() }
            .help("Stili e formato")
            .popover(isPresented: $showFormat, arrowEdge: .bottom) { if let controller { FormatPanel(editor: controller) } }
        Button("Checklist", systemImage: "checklist") { controller?.view.setKind(.check) }.help("Checklist (⇧⌘L)")
        Button("Tabella", systemImage: "tablecells") { controller?.view.insertTable() }.help("Aggiungi tabella (⌥⌘T)")
        Menu("Allega", systemImage: "paperclip") {
            Button("Allega file…", systemImage: "doc") { controller?.chooseFiles() }
            Button("Foto o video…", systemImage: "photo") { controller?.chooseFiles(images: true) }
            Button("Registra audio", systemImage: "waveform") { controller?.startRecording() }.disabled(controller?.recorder.isRecording == true)
            Divider()
            Button("Collega un file…", systemImage: "doc.text.magnifyingglass") { controller?.chooseLinkedFile() }
            Button("Allega l'email scelta in Mail", systemImage: "envelope") { if let controller { MailBridge.attachSelection(controller.library) { controller.view.insertLink($0) } } }
            Button("Aggiungi link…", systemImage: "link") { controller?.editLink() }.disabled(controller?.hasSelection != true)
        }.menuIndicator(.hidden).help("Allega file, foto, audio o link")
    }
}

private struct NoteTools: View {
    @Environment(Navigator.self) private var navigator
    let open: OpenPage<EditorController>

    var body: some View {
        if let note = navigator.library.note(open.id) {
            ShareLink(item: Markdown.export(note.document), subject: Text(note.displayTitle)) { Label("Condividi", systemImage: "square.and.arrow.up") }
                .help("Condividi il testo della nota")
            Menu("Altro", systemImage: "ellipsis") {
                NoteActions(note: note, find: { open.controller?.find(.showFindInterface) }, count: { count(note) }) { open.controller?.save() }
            }.menuIndicator(.hidden).help("Altre azioni sulla nota")
        }
    }

    private func count(_ note: Note) -> String {
        let text = note.document.plainText, words = text.split(whereSeparator: \.isWhitespace).count
        return "\(words) parol\(words == 1 ? "a" : "e"), \(text.count) caratteri"
    }
}

private struct EditorPage: View {
    @Environment(Navigator.self) private var navigator
    let note: Note
    let open: OpenPage<EditorController>
    @State private var controller: EditorController?

    var body: some View {
        Group {
            if let controller {
                VStack(spacing: 0) {
                    NoteDate(note: note)
                    if note.deleted != nil { TrashBar(note: note) }
                    EditorView(controller: controller, document: note.document, icon: note.noteIcon, iconColor: note.iconTheme, editable: note.deleted == nil, scale: navigator.scale)
                    if controller.recorder.isRecording { RecordingBar(editor: controller) }
                }
            } else { Color.clear }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            let navigator = navigator
            let new = EditorController(noteID: note.id, library: navigator.library, scale: navigator.scale)
            new.view.openLink = { [weak navigator] in navigator?.open($0, newWindow: $1) }
            new.onFocus = { [weak navigator, weak new] in navigator?.editor = new }
            controller = new
            open.controller = new
            open.id = note.id
            navigator.editor = new
            if note.document.isBlank { Task { new.focus() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if let controller, controller.view.window === event.object as? NSWindow { navigator.editor = controller }
        }
        .onChange(of: note.document.linkedFiles.map { ChipLook(Link(url: Link.address($0), title: ""), in: navigator.library) }) { controller?.view.refreshChips() }
        .onDisappear {
            controller?.finishRecording()
            controller?.save()
            if navigator.editor === controller { navigator.editor = nil }
        }
    }
}

/// Data in cima alla pagina.
struct NoteDate: View {
    let note: Note
    var body: some View {
        Text(note.modified.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "it_IT"))))
            .font(.caption).foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 4)
            .help("Creata il " + note.created.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "it_IT"))))
    }
}

struct TrashBar: View {
    @Environment(Navigator.self) private var navigator
    let note: Note
    var body: some View {
        HStack {
            Text("Quest\(note.document.kind == .note ? "a nota" : note.document.kind == .board ? "a bacheca" : "a pagina") è tra le eliminate.")
            Button("Ripristina") { navigator.library.restore([note.id]) }.tint(nil)
        }.padding(8)
    }
}

/// Menu Altro, comune a note e bacheche. `save` scrive le modifiche in corso prima di esportare.
struct NoteActions: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.openWindow) private var openWindow
    let note: Note
    /// Assente nelle pagine matematiche.
    var find: (() -> Void)?
    let count: () -> String
    let save: () -> Void

    var body: some View {
        Button(note.pinned ? "Non fissare più" : "Fissa in alto", systemImage: note.pinned ? "pin.slash" : "pin") { navigator.library.togglePin([note.id]) }
        Button(note.locked ? "Rimuovi protezione" : "Proteggi con password…", systemImage: note.locked ? "lock.open" : "lock") { navigator.toggleLock(note.id) }
        Divider()
        if let find { Button(note.document.board == nil ? "Trova nella nota…" : "Trova nella bacheca…", systemImage: "magnifyingglass", action: find) }
        Menu("Sposta in", systemImage: "folder") {
            Button("Nessuna cartella") { navigator.library.move([note.id], to: nil) }.disabled(note.folder == nil)
            Divider()
            ForEach(navigator.library.folders.filter { $0.rule == nil }) { f in
                Button(f.name) { navigator.library.move([note.id], to: f.id) }.disabled(f.id == note.folder)
            }
        }
        Button("Duplica", systemImage: "plus.square.on.square") { navigator.duplicate(note.id) }.disabled(note.locked)
        Button("Apri in una nuova finestra", systemImage: "macwindow") { openWindow(id: "note", value: note.id) }
        Divider()
        Menu("Esporta", systemImage: "arrow.up.doc") {
            Button("PDF…") { withSavedNote { Export.pdf($0, navigator.library) } }
            Button(note.document.kind == .math ? "Typst…" : "Markdown…") { withSavedNote { Export.text($0, navigator.library) } }
        }
        Button("Stampa…", systemImage: "printer") { withSavedNote { Export.print($0, navigator.library) } }
        Divider()
        Section(count()) {
            Button("Elimina", systemImage: "trash", role: .destructive) { navigator.remove([note.id]) }
        }
    }

    private func withSavedNote(_ action: (Note) -> Void) {
        save()
        if let saved = navigator.library.note(note.id) { action(saved) }
    }
}

private struct RecordingBar: View {
    let editor: EditorController

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").foregroundStyle(.red).symbolEffect(.variableColor.iterative).accessibilityHidden(true)
            if let start = editor.recorder.started { Text(start, style: .timer).monospacedDigit() }
            Spacer()
            Button("Annulla") { editor.recorder.discard() }.tint(nil)
            Button("Fine") { editor.finishRecording() }.buttonStyle(.borderedProminent)
        }
        .padding(12).background(.bar)
        .accessibilityElement(children: .contain).accessibilityLabel("Registrazione in corso")
    }
}

private struct EditorView: NSViewRepresentable {
    let controller: EditorController
    let document: NoteDocument
    let icon: NoteIcon?
    let iconColor: Theme?
    let editable: Bool
    let scale: Double
    @Environment(\.theme) private var theme

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = controller.view
        controller.view.frame.size.width = scroll.contentSize.width
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        controller.view.isEditable = editable
        controller.view.setScale(scale)
        controller.view.setTheme(theme)
        controller.view.icon = icon
        controller.view.iconColor = iconColor
        controller.sync(with: document)
    }
}

/// Pannello Aa: carattere ed evidenziatore in alto, stile del paragrafo ed elenchi sotto.
private struct FormatPanel: View {
    let editor: EditorController
    @AppStorage("highlight") private var color: Highlight = .orange

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                inline("Grassetto", "bold", \.bold, "⌘B")
                inline("Corsivo", "italic", \.italic, "⌘I")
                inline("Sottolineato", "underline", \.underline, "⌘U")
                inline("Barrato", "strikethrough", \.strike, "⇧⌘X")
                Divider().frame(height: 22)
                button("Evidenzia", "highlighter", editor.inline.highlight != nil, "⇧⌘E") { editor.toggleHighlight() }
                Menu {
                    ForEach(Highlight.allCases, id: \.self) { c in
                        Toggle(isOn: Binding(get: { c == color }, set: { _ in editor.highlight(c) })) {
                            MenuLabel(title: c.label, image: c.swatch)
                        }
                    }
                } label: { Image(nsImage: color.swatch).frame(width: 18, height: 26).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Colore dell'evidenziatore").accessibilityLabel("Colore dell'evidenziatore: \(color.label)")
            }.padding(.horizontal, 8)
            line
            style("Titolo", .title, .system(size: 20, weight: .bold), "⇧⌘T")
            style("Intestazione", .heading, .system(size: 16, weight: .bold), "⇧⌘H")
            style("Sottointestazione", .subheading, .system(size: 13, weight: .bold), "⇧⌘J")
            style("Corpo", .body, .system(size: 13), "⇧⌘B")
            style("Monospaziato", .mono, .system(size: 12, design: .monospaced), "⇧⌘M")
            style("• Elenco puntato", .bullet, .system(size: 13), "⇧⌘7")
            style("– Elenco con trattini", .dash, .system(size: 13), "⇧⌘8")
            style("1. Elenco numerato", .number, .system(size: 13), "⇧⌘9")
            line
            row(editor.block.quote, "Citazione", "⌘'") { editor.toggleQuote() } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1).fill(.secondary).frame(width: 2.5, height: 14)
                    Text("Citazione").font(.system(size: 13))
                }
            }
        }
        .padding(.vertical, 8).frame(width: 204)
    }

    private var line: some View { Divider().padding(.horizontal, 8).padding(.vertical, 5) }

    private func inline(_ name: String, _ icon: String, _ path: WritableKeyPath<Inline, Bool>, _ keys: String) -> some View {
        button(name, icon, editor.inline[keyPath: path], keys) { editor.toggle(path) }
    }

    private func button(_ name: String, _ icon: String, _ on: Bool, _ keys: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity).frame(height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain).help("\(name) (\(keys))").accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func style(_ name: String, _ kind: Block.Kind, _ font: Font, _ keys: String) -> some View {
        row(editor.block.kind == kind, name, keys) { editor.view.setKind(kind) } label: { Text(name).font(font) }
    }

    private func row(_ active: Bool, _ name: String, _ keys: String, _ run: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        FormatRow(active: active, run: run, label: label()).help("\(name) (\(keys))").accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct FormatRow<Content: View>: View {
    let active: Bool
    let run: () -> Void
    let label: Content
    @State private var hovering = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(active ? 1 : 0).frame(width: 16).accessibilityHidden(true)
                label
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 28)
            .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.horizontal, 6).onHover { hovering = $0 }
    }
}
