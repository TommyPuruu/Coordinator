import SwiftUI

struct NotesColumn: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        let groups = navigator.groups
        let count = groups.reduce(0) { $0 + $1.notes.count }
        Group {
            if navigator.showAttachments { AttachmentsGrid() }
            else if groups.isEmpty { empty }
            else if navigator.mode == .list { list(groups) }
            else { gallery(groups) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let tags = navigator.selectedTags {
                VStack(alignment: .leading, spacing: 8) {
                    Text(describe(tags)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                }.padding(.horizontal, 16).padding(.top, 8)
            }
        }
        .navigationTitle(navigator.placeTitle)
        .navigationSubtitle(navigator.showAttachments ? attachmentCount : count == 1 ? "1 nota" : "\(count) note")
        .toolbar {
            ToolbarItem {
                ListOptions()
            }
        }
    }

    private func describe(_ tags: Set<String>) -> AttributedString {
        let names = tags.sorted().map { "**#\($0)**" }.joined(separator: ", ")
        let text = switch tags.count {
        case 0: "Note con almeno un tag."
        case 1: "Note con il tag \(names)."
        default: navigator.anyTag ? "Note con **almeno uno** dei tag selezionati: \(names)." : "Note con **tutti** i tag selezionati: \(names)."
        }
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    private var attachmentCount: String {
        let n = navigator.attachments.count
        return n == 1 ? "1 allegato" : "\(n) allegati"
    }

    @ViewBuilder private var empty: some View {
        if navigator.isSearching { ContentUnavailableView.search(text: navigator.search) }
        else if navigator.place == .trash {
            ContentUnavailableView("Nessuna nota eliminata", systemImage: "trash", description: Text("Le note eliminate restano qui per \(Library.trashDays) giorni."))
        } else {
            ContentUnavailableView("Nessuna nota", systemImage: "note.text", description: Text("Premi ⌘N per scriverne una."))
        }
    }

    private func list(_ groups: [NoteGroup]) -> some View {
        List(selection: Bindable(navigator).selection) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.notes) { note in
                        NoteRow(note: note).draggable(note.id.uuidString)
                            .listRowBackground(navigator.selection.contains(note.id) ? SelectedRow(focused: listFocused) : nil)
                    }
                }
                header: { if !group.id.isEmpty { Text(group.id).font(.headline).foregroundStyle(.primary) } }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { NoteMenu(ids: $0) } primaryAction: { ids in
            if let id = ids.first { open(id) }
        }
        .focused($listFocused)
        .onDeleteCommand { navigator.trashSelection() }
    }

    @FocusState private var listFocused: Bool
    @Environment(\.openWindow) private var openWindow
    private func open(_ id: UUID) { openWindow(id: "note", value: id) }

    private func gallery(_ groups: [NoteGroup]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 200), spacing: 14)], alignment: .leading, spacing: 16) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.notes) { note in
                            Button {
                                if NSEvent.modifierFlags.contains(.command) { navigator.selection.formSymmetricDifference([note.id]) }
                                else { navigator.selection = [note.id] }
                            } label: { NoteCard(note: note, selected: navigator.selection.contains(note.id)) }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture(count: 2).onEnded { open(note.id) })
                                .draggable(note.id.uuidString)
                                .contextMenu { NoteMenu(ids: navigator.selection.contains(note.id) ? navigator.selection : [note.id]) }
                        }
                    } header: {
                        if !group.id.isEmpty { Text(group.id).font(.headline).foregroundStyle(.secondary).padding(.top, 4) }
                    }
                }
            }.padding(14)
        }
    }
}

private struct ListOptions: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        Menu("Altro", systemImage: "ellipsis") {
            Picker("Mostra come", selection: $navigator.mode) {
                Label("Elenco", systemImage: "list.bullet").tag(ListMode.list)
                Label("Galleria", systemImage: "square.grid.2x2").tag(ListMode.gallery)
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Picker("Ordina per", systemImage: "arrow.up.arrow.down", selection: $navigator.sort) {
                ForEach(SortOrder.allCases, id: \.self) { Text($0.label) }
            }.pickerStyle(.menu)
            Toggle("Raggruppa per data", systemImage: "calendar", isOn: $navigator.groupByDate).disabled(navigator.sort == .title)
            Toggle("Mostra allegati", systemImage: "paperclip", isOn: $navigator.showAttachments)
            if let folder = navigator.folder {
                Divider()
                FolderMenu(folder: folder)
            }
        }.menuIndicator(.hidden).help("Vista, ordinamento e cartella")
    }
}

private struct NoteRow: View {
    @Environment(Navigator.self) private var navigator
    let note: Note

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbol = note.symbol { NoteIconView(symbol: symbol, color: note.iconTheme).font(.system(size: 21)).frame(width: 30) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if note.locked { Image(systemName: "lock.fill").font(.caption).accessibilityLabel("Protetta") }
                    Text(note.displayTitle).fontWeight(.semibold).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(navigator.date(note).shortLabel).monospacedDigit().layoutPriority(1)
                    Text(note.locked ? "Protetta" : note.snippet).foregroundStyle(.secondary).lineLimit(1)
                }.font(.callout)
                if let name = folderName {
                    Label(name, systemImage: "folder").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !note.locked, let file = note.document.files.first(where: Attachments.isImage) {
                Thumbnail(url: navigator.library.fileURL(file, in: note.id)).frame(width: 40, height: 40)
                    .clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
            }
        }.padding(.vertical, 5)
    }

    /// Superfluo quando si sta già guardando quella cartella.
    private var folderName: String? {
        if navigator.folder != nil, navigator.folder?.rule == nil { return nil }
        return navigator.library.folders.first { $0.id == note.folder }?.name
    }
}

private struct NoteCard: View {
    @Environment(Navigator.self) private var navigator
    let note: Note
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if note.locked { Image(systemName: "lock.fill").font(.title).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    Text(note.document.plainText.prefix(500)).font(.system(size: 8)).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
                }
            }
            .frame(height: 130)
            .background(.background.secondary, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: selected ? 3 : 1) }
            HStack(spacing: 4) {
                if let symbol = note.symbol { NoteIconView(symbol: symbol, color: note.iconTheme).font(.system(size: 17)) }
                if note.pinned { Image(systemName: "pin.fill").font(.caption2).accessibilityLabel("Fissata") }
                Text(note.displayTitle).fontWeight(.medium).lineLimit(1)
            }
            Text(navigator.date(note).shortLabel).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Del colore scelto o del tema, tranne sulla riga selezionata dove si confonderebbe con lo sfondo.
struct NoteIconView: View {
    @Environment(\.backgroundProminence) private var prominence
    let symbol: Note.Symbol
    let color: Theme?

    var body: some View {
        Image(systemName: symbol.name).foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.tint))
            .accessibilityLabel(symbol.label)
    }
}

extension Note {
    struct Symbol { var name: String; var label: String }
    /// Icona scelta, oppure quella del tipo di file.
    var symbol: Symbol? {
        if let icon = noteIcon { return Symbol(name: icon.symbol, label: icon.label) }
        return document.kind == .note ? nil : Symbol(name: document.kind.symbol, label: document.kind.label)
    }
}

struct NoteMenu: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.openWindow) private var openWindow
    let ids: Set<UUID>

    var body: some View {
        if ids.isEmpty {
            ForEach(FileKind.allCases, id: \.self) { kind in Button(kind.newLabel) { navigator.newNote(kind) } }
        }
        else if navigator.place == .trash {
            Button("Ripristina") { navigator.library.restore(ids); navigator.selection = [] }
            Button("Elimina definitivamente…", role: .destructive) { navigator.remove(ids) }
        } else {
            let notes = navigator.library.notes.filter { ids.contains($0.id) }
            if ids.count == 1, let note = notes.first {
                Button("Apri in una nuova finestra") { openWindow(id: "note", value: note.id) }
                Divider()
            }
            Button(notes.allSatisfy(\.pinned) ? "Non fissare più" : "Fissa in alto") { navigator.library.togglePin(ids) }
            if ids.count == 1, let note = notes.first {
                Button(note.locked ? "Rimuovi protezione" : "Proteggi con password…") { navigator.toggleLock(note.id) }
                Button("Duplica") { navigator.duplicate(note.id) }.disabled(note.locked)
            }
            IconMenu(library: navigator.library, ids: ids)
            Menu("Sposta in") {
                Button("Nessuna cartella") { navigator.library.move(ids, to: nil) }
                Divider()
                ForEach(navigator.library.folders.filter { $0.rule == nil }) { f in Button(f.name) { navigator.library.move(ids, to: f.id) } }
            }
            Divider()
            Button("Elimina", role: .destructive) { navigator.remove(ids) }
        }
    }
}

@MainActor private let thumbnails: NSCache<NSURL, NSImage> = { let cache = NSCache<NSURL, NSImage>(); cache.countLimit = 200; return cache }()

/// Miniatura di un'immagine allegata. Si prepara fuori dal thread principale, così l'elenco scorre senza scatti.
struct Thumbnail: View {
    let url: URL?
    @State private var made: NSImage?

    var body: some View {
        Group {
            if let image = made ?? url.flatMap({ thumbnails.object(forKey: $0 as NSURL) }) { Image(nsImage: image).resizable().scaledToFill() }
            else { Rectangle().fill(.quaternary) }
        }
        .task(id: url) {
            made = nil
            guard let url, thumbnails.object(forKey: url as NSURL) == nil, let small = await Self.read(url) else { return }
            let image = NSImage(cgImage: small, size: .zero)
            thumbnails.setObject(image, forKey: url as NSURL)
            if !Task.isCancelled { made = image }
        }
    }

    @concurrent private nonisolated static func read(_ url: URL) async -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { Attachments.reduced($0, to: 360) }
    }
}

extension Date {
    /// Ora per oggi, giorno della settimana per gli ultimi sei giorni, altrimenti la data.
    var shortLabel: String {
        let calendar = Calendar.current, locale = Locale(identifier: "it_IT")
        if calendar.isDateInToday(self) { return formatted(.dateTime.hour().minute().locale(locale)) }
        if calendar.isDateInYesterday(self) { return "Ieri" }
        if self > .now.addingTimeInterval(-6 * 86_400) { return formatted(.dateTime.weekday(.wide).locale(locale)) }
        return formatted(.dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits).locale(locale))
    }
}

/// Sfondo della nota selezionata. Quello di sistema segue il colore d'accento del Mac e non quello scelto nelle Impostazioni.
private struct SelectedRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.appearsActive) private var active
    let focused: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(focused && active ? Color(nsColor: theme.selection) : Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
            .padding(.horizontal, 10)
    }
}
