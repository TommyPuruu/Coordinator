import SwiftUI

/// Elenco dei file da collegare: si cerca scrivendo, frecce e Invio scelgono.
struct FilePicker: View {
    let library: Library
    /// File da non proporre: quello aperto e quelli già collegati.
    var excluding: Set<UUID> = []
    let choose: (Link) -> Void
    @State private var text = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    static func matches(_ library: Library, _ text: String, excluding: Set<UUID> = []) -> [Note] {
        let words = text.split(separator: " ")
        return Array(library.notes.filter { note in
            note.deleted == nil && !excluding.contains(note.id) && !(note.title.isEmpty && note.document.isBlank && !note.locked) && words.allSatisfy { note.displayTitle.localizedStandardContains($0) }
        }.sorted { $0.modified > $1.modified }.prefix(60))
    }

    var body: some View {
        let found = Self.matches(library, text, excluding: excluding)
        VStack(alignment: .leading, spacing: 2) {
            TextField("Cerca una nota, una bacheca o una pagina", text: $text).textFieldStyle(.plain).focused($focused).padding(.horizontal, 8).padding(.vertical, 5)
                .onSubmit { pick(found) }
                .onKeyPress(.downArrow) { index = min(index + 1, max(0, found.count - 1)); return .handled }
                .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                .onChange(of: text) { index = 0 }
            Divider().padding(.bottom, 3)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { i, note in
                            MenuRow { choose(Link(note)) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: note.symbol?.name ?? note.document.kind.symbol).foregroundStyle(note.iconTheme.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.tint)).frame(width: 18).accessibilityHidden(true)
                                    Text(note.displayTitle).lineLimit(1)
                                    Spacer(minLength: 6)
                                    if let folder = library.folders.first(where: { $0.id == note.folder }) { Text(folder.name).font(.callout).foregroundStyle(.tertiary).lineLimit(1) }
                                }
                            }
                            .background(.quaternary.opacity(i == index ? 1 : 0), in: .rect(cornerRadius: 6)).id(i)
                        }
                        if found.isEmpty { Text("Nessun file con questo nome.").font(.callout).foregroundStyle(.secondary).padding(8) }
                    }
                }.scrollBounceBehavior(.basedOnSize).frame(height: min(252, CGFloat(max(1, found.count)) * 28 + 4))
                    .onChange(of: index) { scroll.scrollTo(index) }
            }
        }
        .padding(6).frame(width: 320)
        .onAppear { focused = true }
    }

    private func pick(_ found: [Note]) { if found.indices.contains(index) { choose(Link(found[index])) } }
}

/// Riga di un collegamento nelle attività: un clic lo apre, con ⌘ in una finestra propria.
struct LinkLabel: View {
    @Environment(Navigator.self) private var navigator
    let link: Link
    var small = false

    var body: some View {
        let look = ChipLook(link, in: navigator.library)
        Button { navigator.open(link, newWindow: NSEvent.modifierFlags.contains(.command)) } label: {
            HStack(spacing: 4) {
                Image(systemName: look.symbol).foregroundStyle(look.color.map { AnyShapeStyle(Color(nsColor: $0)) } ?? AnyShapeStyle(.tint)).frame(width: small ? 13 : 16).accessibilityHidden(true)
                Text(look.title).lineLimit(1)
            }
            .font(.system(size: small ? 11 : 13)).padding(.horizontal, 6).frame(height: small ? 19 : 22)
            .background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 5)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(link.isMail ? "Apri l'email in Mail" : "Apri «\(look.title)». Con ⌘ in una nuova finestra.")
    }
}

/// Ciò che si può lasciare su una bacheca: un file dall'elenco delle note o un'email da Mail.
struct DroppedLink: Transferable {
    var text: String
    var name: String?

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in DroppedLink(text: url.absoluteString) })
        ProxyRepresentation(importing: { (text: String) in DroppedLink(text: text) })
    }

    @MainActor func link(in library: Library) -> Link? {
        if let id = UUID(uuidString: text) { return library.note(id).map(Link.init) }
        if let id = Link.target(text)?.file { return library.note(id).map(Link.init) }
        guard text.hasPrefix("message:") || text.hasPrefix("http") else { return nil }
        // Il titolo di un'email trascinata sta negli appunti del trascinamento, non nell'indirizzo.
        let name = NSPasteboard(name: .drag).string(forType: NSPasteboard.PasteboardType("public.url-name"))
        return Link(url: text, title: name ?? (Link.isMail(text) ? "Email" : URL(string: text)?.host() ?? text))
    }
}
