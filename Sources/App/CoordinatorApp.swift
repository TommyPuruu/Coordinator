import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onQuit: () -> Void = {}
    func applicationWillTerminate(_ notification: Notification) { onQuit() }
    var onOpen: (String) -> Void = { _ in }
    /// Indirizzi arrivati prima che la finestra fosse pronta.
    private var waiting: [String] = []
    func application(_ application: NSApplication, open urls: [URL]) { waiting += urls.map(\.absoluteString); openWaiting() }
    func ready(_ open: @escaping (String) -> Void) { onOpen = open; isReady = true; openWaiting() }
    private var isReady = false
    private func openWaiting() { if isReady { let urls = waiting; waiting = []; urls.forEach(onOpen) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct CoordinatorApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var navigator: Navigator
    @State private var services: Services

    init() {
        Theme.registerSystemAccent()
        let library = Library()
        _navigator = State(initialValue: Navigator(library: library))
        _services = State(initialValue: Services(library: library))
    }

    var body: some Scene {
        Window("Coordinator", id: "main") {
            MainView()
                .themed()
                .environment(navigator)
                .environment(services)
                .onAppear {
                    services.start()
                    delegate.onQuit = { [navigator] in navigator.editor?.finishRecording(); navigator.saveActive(); Library.flush() }
                    delegate.ready { [navigator] in navigator.open(Link(url: $0, title: "")) }
                }
        }
        .defaultSize(width: 1120, height: 720)
        .commands { AppCommands(navigator: navigator) }

        WindowGroup("Nota", id: "note", for: UUID.self) { $id in
            NoteWindow(id: id).themed().environment(navigator).environment(services)
        }
        .defaultSize(width: 640, height: 640)
        .commandsRemoved()
        .restorationBehavior(.disabled)

        Window("Scorciatoie da tastiera", id: "shortcuts") { ShortcutsView() }
            .windowResizability(.contentSize)
            .commandsRemoved()
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)

        Settings { SettingsView().themed().environment(navigator).environment(services) }
    }
}

struct AppCommands: Commands {
    let navigator: Navigator
    @Environment(\.openWindow) private var openWindow

    private var editor: EditorController? { navigator.editor }
    private var board: BoardController? { navigator.board }
    /// Attività selezionata nella bacheca: in quel caso duplica ed elimina agiscono su di lei e non sulla nota.
    private var card: UUID? { board?.selected }

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Annulla", systemImage: "arrow.uturn.backward") { send("undo:", { $0.undo(nil) }, { $0.undo() }) }.keyboardShortcut("z")
            Button("Ripristina", systemImage: "arrow.uturn.forward") { send("redo:", { $0.redo(nil) }, { $0.redo() }) }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("Scorciatoie da tastiera") { openWindow(id: "shortcuts") }.keyboardShortcut("/")
        }
        CommandGroup(replacing: .newItem) {
            Button("Nuova nota", systemImage: "square.and.pencil") { openWindow(id: "main"); navigator.newNote() }.keyboardShortcut("n")
            Button("Nuova bacheca", systemImage: FileKind.board.symbol) { openWindow(id: "main"); navigator.newNote(.board) }.keyboardShortcut("n", modifiers: [.command, .option])
            Button("Nuova pagina matematica", systemImage: FileKind.math.symbol) { openWindow(id: "main"); navigator.newNote(.math) }.keyboardShortcut("n", modifiers: [.command, .control])
            Button("Nuova cartella…", systemImage: "folder.badge.plus") { navigator.dialog = .newFolder(parent: nil) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Nuova cartella smart…", systemImage: "gearshape") { navigator.dialog = .newSmart }
            Menu("Note recenti", systemImage: "clock") {
                ForEach(navigator.recent) { note in Button(note.displayTitle) { openWindow(id: "main"); navigator.show(note.id) } }
            }
            Divider()
            Button("Apri in una nuova finestra", systemImage: "macwindow") { if let n = navigator.commandNote { openWindow(id: "note", value: n.id) } }
                .disabled(navigator.commandNote == nil)
        }
        CommandGroup(before: .windowArrangement) {
            // Dalla finestra principale apre la nota in una finestra propria che resta sopra le altre.
            Toggle("Tieni la nota in primo piano", isOn: Binding(get: { navigator.commandNote.map { navigator.floating.contains($0.id) } ?? false }, set: { on in
                guard let id = navigator.commandNote?.id else { return }
                if on { navigator.floating.insert(id); openWindow(id: "note", value: id) } else { navigator.floating.remove(id) }
            })).disabled(navigator.commandNote == nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Importa testo, Markdown o Typst…", systemImage: "square.and.arrow.down") { navigator.importFiles() }
            Menu("Esporta", systemImage: "square.and.arrow.up") {
                Button("PDF…") { withNote { Export.pdf($0, navigator.library) } }
                Button(navigator.commandNote?.document.kind == .math ? "Typst…" : "Markdown…") { withNote { Export.text($0, navigator.library) } }
            }.disabled(!readable)
            Divider()
            if let note = navigator.commandNote {
                Button(note.pinned ? "Non fissare più" : "Fissa in alto", systemImage: "pin") { navigator.library.togglePin([note.id]) }
                Button(note.locked ? "Rimuovi protezione" : "Proteggi con password…", systemImage: "lock") { navigator.toggleLock(note.id) }
                Button(card == nil ? "Duplica" : "Duplica attività", systemImage: "plus.square.on.square") { if let card { board?.duplicate(card) } else { navigator.duplicate(note.id) } }
                    .keyboardShortcut("d").disabled(note.locked && card == nil)
            }
            IconMenu(library: navigator.library, ids: navigator.commandTargets).disabled(navigator.commandTargets.isEmpty)
            Button(card == nil ? "Elimina nota" : "Elimina attività", systemImage: "trash") { if let card { board?.remove(card) } else { navigator.remove(navigator.commandTargets) } }
                .keyboardShortcut(.delete).disabled(navigator.commandTargets.isEmpty)
            Button("Blocca le note protette", systemImage: "lock.fill") { navigator.saveActive(); navigator.library.lockAll() }.disabled(!navigator.library.isUnlocked)
        }
        CommandGroup(replacing: .printItem) {
            Button("Stampa…", systemImage: "printer") { withNote { Export.print($0, navigator.library) } }.keyboardShortcut("p").disabled(!readable)
        }
        CommandGroup(after: .pasteboard) {
            Button("Incolla e adatta stile") { editor?.view.pasteAsPlainText(nil) }.keyboardShortcut("v", modifiers: [.command, .option, .shift]).disabled(editor == nil)
            Button("Copia come Markdown") { editor?.view.copyMarkdown() }.disabled(editor?.hasSelection != true)
            Button("Incolla come Markdown") { editor?.view.pasteMarkdown() }.disabled(editor == nil)
            Divider()
            Button("Allega file…", systemImage: "paperclip") { editor?.chooseFiles() }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(editor == nil)
            Button("Rinomina allegato…", systemImage: "pencil") { if let e = editor, let file = e.file { navigator.dialog = .renameFile(file, note: e.noteID) } }.disabled(editor?.file == nil)
            Button("Registra audio", systemImage: "waveform") { editor?.startRecording() }.disabled(editor == nil || editor?.recorder.isRecording == true)
            Button("Collega un file…", systemImage: "doc.text.magnifyingglass") { if let editor { editor.chooseLinkedFile() } else { navigator.math?.isLinking = true } }
                .keyboardShortcut("k", modifiers: [.command, .option]).disabled(editor == nil && navigator.math == nil)
            Button("Allega l'email scelta in Mail", systemImage: "envelope") { attachMail() }.disabled(editor == nil && navigator.math == nil && card == nil)
            Button("Aggiungi link…", systemImage: "link") { editor?.editLink() }.keyboardShortcut("k").disabled(editor?.hasSelection != true)
        }
        CommandGroup(replacing: .textEditing) {
            Button("Aggiungi linea divisoria") { editor?.view.insertDivider() }.keyboardShortcut("-", modifiers: [.command, .option]).disabled(editor == nil)
            Divider()
            Button("Cerca nelle note…") { navigator.searchRequest += 1 }.keyboardShortcut("f", modifiers: [.command, .option])
            Button(board == nil ? "Trova nella nota…" : "Trova nella bacheca…") { if let board { board.isSearching = true } else { editor?.find(.showFindInterface) } }.keyboardShortcut("f").disabled(editor == nil && board == nil)
            Button("Trova e sostituisci…") { editor?.find(.showReplaceInterface) }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(editor == nil)
            Button("Trova successivo") { editor?.find(.nextMatch) }.keyboardShortcut("g").disabled(editor == nil)
        }
        CommandGroup(replacing: .textFormatting) { if let board { boardMenu(board) } else if let math = navigator.math { mathMenu(math) } else { formatMenu.disabled(editor == nil) } }
        CommandGroup(before: .toolbar) {
            Picker("Mostra come", selection: Bindable(navigator).mode) {
                Text("Elenco").tag(ListMode.list).keyboardShortcut("1")
                Text("Galleria").tag(ListMode.gallery).keyboardShortcut("2")
            }.pickerStyle(.inline)
            Picker("Ordina per", selection: Bindable(navigator).sort) { ForEach(SortOrder.allCases, id: \.self) { Text($0.label) } }
            Toggle("Raggruppa per data", isOn: Bindable(navigator).groupByDate)
            Toggle("Mostra allegati", isOn: Bindable(navigator).showAttachments)
            Toggle("Mostra conteggio note", isOn: Bindable(navigator).showCounts)
            Divider()
            Group {
                Button("Chiudi sezione") { editor?.view.setSection(collapsed: true) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Apri sezione") { editor?.view.setSection(collapsed: false) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Chiudi tutte le sezioni") { editor?.view.setAllSections(collapsed: true) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option, .shift])
                Button("Apri tutte le sezioni") { editor?.view.setAllSections(collapsed: false) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option, .shift])
            }.disabled(editor == nil)
            Divider()
            Button("Ingrandisci testo") { navigator.zoom(0.1) }.keyboardShortcut("+")
            Button("Riduci testo") { navigator.zoom(-0.1) }.keyboardShortcut("-")
            Button("Dimensioni reali") { navigator.scale = 1 }.keyboardShortcut("0")
            Divider()
        }
        ImportFromDevicesCommands()
        SidebarCommands()
        ToolbarCommands()
    }

    @ViewBuilder private func boardMenu(_ board: BoardController) -> some View {
        Button("Nuova attività") { board.startDraft() }.keyboardShortcut(.return)
        Button("Nuovo stato") { board.addState() }
        Divider()
        Group {
            Button("Apri attività") { board.opened = board.selected }
            Menu("Sposta in") {
                ForEach(board.board.states) { state in
                    Toggle(isOn: Binding(get: { board.board.card(card)?.state == state.id }, set: { _ in if let card { board.edit { $0.move(card, to: state.id) } } })) { StateName(state: state) }
                }
            }
            Button("Sposta nello stato precedente") { if let card { board.shiftState(card, by: -1) } }.keyboardShortcut(.leftArrow, modifiers: [.command, .control])
            Button("Sposta nello stato successivo") { if let card { board.shiftState(card, by: 1) } }.keyboardShortcut(.rightArrow, modifiers: [.command, .control])
            Group {
                Button("Sposta su") { if let card { board.shift(card, by: -1) } }.keyboardShortcut(.upArrow, modifiers: [.command, .control])
                Button("Sposta giù") { if let card { board.shift(card, by: 1) } }.keyboardShortcut(.downArrow, modifiers: [.command, .control])
            }.disabled(board.options.sort != .manual)
        }.disabled(card == nil)
        Divider()
        Picker("Vista", selection: Bindable(board).options.layout) { ForEach(BoardOptions.Layout.allCases, id: \.self) { Text($0.label) } }
    }

    @ViewBuilder private func mathMenu(_ page: MathController) -> some View {
        Button("Formula") { page.addFormula() }.keyboardShortcut("m", modifiers: [.command, .option])
        Button("Grafico") { page.addGraph() }.keyboardShortcut("g", modifiers: [.command, .option])
        ForEach(MathSymbol.groups, id: \.name) { group in
            Menu(group.name) { ForEach(group.symbols) { symbol in Button(symbol.label == symbol.name ? symbol.name : "\(symbol.name)  \(symbol.label)") { page.insert(symbol) } } }
        }
        Divider()
        Button("Grassetto") { page.textView?.wrap("*") }.keyboardShortcut("b").disabled(page.editing == nil)
        Button("Corsivo") { page.textView?.wrap("_") }.keyboardShortcut("i").disabled(page.editing == nil)
        Divider()
        Group {
            Button("Sposta blocco su") { if let id = page.editing { page.shift(id, by: -1) } }.keyboardShortcut(.upArrow, modifiers: [.command, .control])
            Button("Sposta blocco giù") { if let id = page.editing { page.shift(id, by: 1) } }.keyboardShortcut(.downArrow, modifiers: [.command, .control])
        }.disabled(page.editing == nil)
    }

    @ViewBuilder private var formatMenu: some View {
        kind("Titolo", .title, "t")
        kind("Intestazione", .heading, "h")
        kind("Sottointestazione", .subheading, "j")
        kind("Corpo", .body, "b")
        kind("Monospaziato", .mono, "m")
        Divider()
        kind("Elenco puntato", .bullet, "7")
        kind("Elenco con trattini", .dash, "8")
        kind("Elenco numerato", .number, "9")
        kind("Checklist", .check, "l")
        Button("Segna come completato") { editor?.view.toggleChecked() }
            .keyboardShortcut("u", modifiers: [.command, .shift]).disabled(editor?.block.kind != .check)
        Menu("Altre azioni checklist") {
            Button("Segna tutto come completato") { editor?.view.editChecklist(.checkAll) }
            Button("Deseleziona tutto") { editor?.view.editChecklist(.uncheckAll) }
            Button("Sposta le voci completate in fondo") { editor?.view.editChecklist(.checkedToBottom) }
            Button("Elimina le voci completate") { editor?.view.editChecklist(.deleteChecked) }
        }
        Toggle("Citazione", isOn: Binding(get: { editor?.block.quote ?? false }, set: { _ in editor?.toggleQuote() })).keyboardShortcut("'")
        Menu("Sposta voce") {
            Button("Su") { editor?.view.moveItem(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .control])
            Button("Giù") { editor?.view.moveItem(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .control])
        }
        Divider()
        Button("Tabella") { editor?.view.insertTable() }.keyboardShortcut("t", modifiers: [.command, .option])
        Divider()
        Menu("Carattere") {
            Button("Grassetto") { editor?.toggle(\.bold) }.keyboardShortcut("b")
            Button("Corsivo") { editor?.toggle(\.italic) }.keyboardShortcut("i")
            Button("Sottolineato") { editor?.toggle(\.underline) }.keyboardShortcut("u")
            Button("Barrato") { editor?.toggle(\.strike) }.keyboardShortcut("x", modifiers: [.command, .shift])
            Button("Evidenzia") { editor?.toggleHighlight() }.keyboardShortcut("e", modifiers: [.command, .shift])
            Menu("Colore evidenziatore") {
                ForEach(Highlight.allCases, id: \.self) { c in
                    Button { editor?.highlight(c) } label: { MenuLabel(title: c.label, image: c.swatch) }
                }
                Divider()
                Button("Nessuno") { editor?.highlight(nil) }
            }
            Divider()
            Button("Copia stile") { editor?.view.copyStyle() }.keyboardShortcut("c", modifiers: [.command, .option])
            Button("Incolla stile") { editor?.view.pasteStyle() }.keyboardShortcut("v", modifiers: [.command, .option])
            Button("Rimuovi stile") { editor?.view.removeStyle() }.disabled(editor?.hasSelection != true)
        }
        Menu("Linguaggio del codice") {
            Toggle("Testo semplice", isOn: Binding(get: { editor?.language == nil }, set: { _ in editor?.view.setLanguage(nil) }))
            Divider()
            ForEach(CodeLanguage.sorted, id: \.self) { language in
                Toggle(language.label, isOn: Binding(get: { editor?.language == language }, set: { _ in editor?.view.setLanguage(language) }))
            }
        }.disabled(editor?.block.kind != .mono)
        Menu("Allineamento") {
            Button("Naturale") { editor?.align(.natural) }
            Button("Al centro") { editor?.align(.center) }
            Button("A destra") { editor?.align(.right) }
            Button("Giustificato") { editor?.align(.justified) }
        }
        Button("Aumenta rientro") { editor?.view.shiftIndent(1) }.keyboardShortcut("]")
        Button("Riduci rientro") { editor?.view.shiftIndent(-1) }.keyboardShortcut("[")
    }

    private func kind(_ title: String, _ kind: Block.Kind, _ key: KeyEquivalent) -> some View {
        Toggle(title, isOn: Binding(get: { editor?.block.kind == kind }, set: { _ in editor?.view.setKind(kind) }))
            .keyboardShortcut(key, modifiers: [.command, .shift])
    }

    /// Se il cursore è in un campo di testo il comando va lì, altrimenti all'editor della nota.
    private func send(_ action: String, _ note: (NoteTextView) -> Void, _ page: (PageController) -> Void) {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector((action)), to: nil, from: nil) }
        else if let editor { note(editor.view) }
        else if let current = navigator.page { page(current) }
    }

    private func attachMail() {
        MailBridge.attachSelection(navigator.library) { [editor, board, card, math = navigator.math] link in
            if let editor { editor.view.insertLink(link) } else if let math { math.insert(link) } else if let card { board?.attach(link, to: card) }
        }
    }

    private var readable: Bool { navigator.commandNote.map { !navigator.library.isSealed($0) } ?? false }

    private func withNote(_ action: (Note) -> Void) {
        navigator.saveActive()
        if let note = navigator.commandNote { action(note) }
    }
}
