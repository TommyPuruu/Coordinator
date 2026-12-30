import SwiftUI

struct MainView: View {
    @Environment(Navigator.self) private var navigator
    @State private var showFailure = false
    @FocusState private var searching: Bool

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } content: {
            NotesColumn().navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 560)
        } detail: {
            DetailView()
        }
        .searchable(text: $navigator.search, tokens: $navigator.tokens, suggestedTokens: .constant(navigator.search.isEmpty ? SearchToken.allCases.filter { !navigator.tokens.contains($0) } : []), prompt: "Cerca") {
            Label($0.label, systemImage: $0.icon)
        }
        .searchFocused($searching)
        .onChange(of: navigator.searchRequest) { searching = true }
        .searchScopes($navigator.scope, activation: .onSearchPresentation) {
            Text(navigator.placeTitle).tag(SearchScope.place)
            if navigator.place != .all { Text("Tutte le note").tag(SearchScope.all) }
        }
        .sheet(item: $navigator.dialog) { DialogView(dialog: $0, navigator: navigator) }
        .alert("Qualcosa non ha funzionato", isPresented: $showFailure) {
            Button("OK") { navigator.library.failure = nil }
        } message: { Text(navigator.library.failure ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            // Senza un editor aperto qui, i menu non devono restare legati a un'altra finestra.
            let isMain = (event.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true
            if isMain, navigator.current.map(navigator.library.isSealed) ?? true { navigator.editor = nil; navigator.page = nil }
        }
        // Un errore di lettura può precedere l'apertura della finestra: per questo si controlla anche all'avvio.
        .task(id: navigator.library.failure) { showFailure = navigator.library.failure != nil }
        .frame(minWidth: 820, minHeight: 440)
        .opensNoteWindows(navigator)
    }
}

struct DetailView: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Group {
            if let note = navigator.current {
                if navigator.library.isSealed(note) { LockedView() } else { NotePage(note: note) }
            } else if navigator.selection.count > 1 {
                ContentUnavailableView("\(navigator.selection.count) note selezionate", systemImage: "doc.on.doc",
                                       description: Text("Trascinale su una cartella per spostarle."))
            } else {
                ContentUnavailableView {
                    Label("Nessuna nota selezionata", systemImage: "note.text")
                } actions: { Button("Nuova nota") { navigator.newNote() }.tint(nil) }
            }
        }
        .toolbar { ToolbarItem { NewNoteButton() } }
    }
}

/// I pulsanti della barra sono viste senza dati propri della nota, e nelle pagine `.id` sta dentro uno `ZStack`, separato da `.toolbar`:
/// così cambiando nota SwiftUI li riconosce uguali e non rifà la barra.
private struct NewNoteButton: View {
    @Environment(Navigator.self) private var navigator
    @State private var choosing = false

    var body: some View {
        Button("Nuova nota", systemImage: "square.and.pencil") {
            if NSEvent.modifierFlags.contains(.option) { choosing = true } else { navigator.newNote() }
        }
        .help("Nuova nota (⌘N). Con ⌥ scegli il tipo di file.")
        .popover(isPresented: $choosing, arrowEdge: .bottom) { KindPanel(isPresented: $choosing) }
    }
}

/// Ciò che i pulsanti della barra devono sapere della pagina aperta.
@MainActor @Observable
final class OpenPage<Controller: AnyObject> {
    var controller: Controller?
    var id: UUID?
}

/// La pagina giusta per il tipo di file. Cambiando nota si rifà la pagina, non la barra degli strumenti: ricrearla costa più di tutto il resto.
struct NotePage: View {
    let note: Note
    var body: some View { 
        switch note.document.kind {
        case .note: EditorPane(note: note)
        case .board: BoardPane(note: note)
        case .math: MathPane(note: note)
        }
     }
}

/// Scelta del tipo di file, con ⌥ clic sul pulsante della nuova nota.
struct KindPanel: View {
    @Environment(Navigator.self) private var navigator
    @Binding var isPresented: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(FileKind.allCases, id: \.self) { kind in
                MenuRow { isPresented = false; navigator.newNote(kind) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbol).foregroundStyle(.tint).frame(width: 20).accessibilityHidden(true)
                        Text(kind.label)
                        Spacer()
                        Text(kind.keys).foregroundStyle(.tertiary)
                    }
                }
            }
        }.padding(6).frame(width: 220)
    }
}

struct NoteWindow: View {
    @Environment(Navigator.self) private var navigator
    let id: UUID?

    var body: some View {
        if let note = navigator.library.note(id) {
            let floats = navigator.floating.contains(note.id)
            Group { if navigator.library.isSealed(note) { LockedView() } else { NotePage(note: note) } }
                .navigationTitle(note.displayTitle)
                .frame(minWidth: 360, minHeight: 260)
                .background(WindowReader { window in
                    window?.identifier = NSWindow.noteIdentifier
                    window?.level = floats ? .floating : .normal
                })
                .opensNoteWindows(navigator)
        } else {
            ContentUnavailableView("Questa nota non esiste più", systemImage: "note.text")
        }
    }
}

extension NSWindow {
    static let noteIdentifier = NSUserInterfaceItemIdentifier("nota-singola")
    /// Finestra che mostra una sola nota.
    var isNoteWindow: Bool { identifier == Self.noteIdentifier }
}

private struct NoteWindowOpener: ViewModifier {
    let navigator: Navigator
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { navigator.openWindow = { [openWindow] id in if let id { openWindow(id: "note", value: id) } else { openWindow(id: "main") } } }
    }
}

extension View {
    /// Permette ai collegamenti di aprire finestre.
    func opensNoteWindows(_ navigator: Navigator) -> some View { modifier(NoteWindowOpener(navigator: navigator)) }
}

struct LockedView: View {
    @Environment(Navigator.self) private var navigator
    @State private var password = ""
    @State private var wrong = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Nota protetta").font(.title2.bold())
            HStack {
                SecureField("Password", text: $password).frame(width: 220).onSubmit(open)
                Button("Sblocca", action: open).disabled(password.isEmpty).tint(nil)
            }
            Text("Password errata.").foregroundStyle(.red).opacity(wrong ? 1 : 0).accessibilityHidden(!wrong)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open() {
        wrong = !navigator.library.unlock(password: password)
        password = ""
    }
}
