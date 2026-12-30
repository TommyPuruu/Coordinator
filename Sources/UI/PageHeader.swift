import SwiftUI

/// Icona, titolo e descrizione in cima a bacheche e pagine matematiche.
struct PageHeader: View {
    @Bindable var page: PageController
    let note: Note
    /// Pagina appena creata: il cursore va nel titolo.
    let isNew: Bool
    /// Dopo Invio nel titolo.
    var next: () -> Void = {}
    @Environment(\.theme) private var theme
    @Environment(Navigator.self) private var navigator
    @State private var choosing = false
    @FocusState private var focus: Field?
    private enum Field { case title, details }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { choosing = true } label: {
                    Image(systemName: note.symbol?.name ?? note.document.kind.symbol).font(.system(size: 20)).foregroundStyle((note.iconTheme ?? theme).color).contentShape(.rect)
                }
                .buttonStyle(.plain).help("Icona").accessibilityLabel("Icona")
                .popover(isPresented: $choosing, arrowEdge: .bottom) { IconPicker(note: note.id, in: navigator.library) }
                TextField("Titolo", text: $page.title).textFieldStyle(.plain).font(.system(size: 22, weight: .bold))
                    .focused($focus, equals: .title).onSubmit { focus = nil; next() }
            }
            // I tag si vedono colorati quando non si sta scrivendo.
            TextField("Aggiungi una descrizione o un #tag", text: $page.details, axis: .vertical).textFieldStyle(.plain).lineLimit(1...5)
                .focused($focus, equals: .details)
                .opacity(focus == .details || page.details.isEmpty ? 1 : 0.011)
                .overlay(alignment: .topLeading) {
                    if focus != .details, !page.details.isEmpty { Text(colored(page.details)).lineLimit(5).allowsHitTesting(false).accessibilityHidden(true) }
                }
        }
        .padding(.horizontal, 32).padding(.bottom, 14)
        .onAppear { if page.title.isEmpty, isNew { Task { focus = .title } } }
    }

    private func colored(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for range in NoteDocument.tagRanges(in: text) {
            if let r = Range<AttributedString.Index>(range, in: out) { out[r].foregroundColor = Color(nsColor: theme.textColor) }
        }
        return out
    }
}

/// Comunica in quale finestra si trova la vista.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    final class Probe: NSView {
        var found: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); found(window) }
    }
    func makeNSView(context: Context) -> Probe { let v = Probe(); v.found = found; return v }
    func updateNSView(_ view: Probe, context: Context) { view.found = found; found(view.window) }
}
