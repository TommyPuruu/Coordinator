import SwiftUI

struct SidebarView: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.theme) private var theme
    private var library: Library { navigator.library }

    var body: some View {
        @Bindable var navigator = navigator
        List(selection: $navigator.place) {
            Section("Cartelle") {
                row("Tutte le note", "folder", .all)
                    .dropDestination(for: String.self) { items, _ in drop(items, on: nil) }
                ForEach(children(nil)) { FolderNode(folder: $0) }
                ForEach(library.folders.filter { $0.rule != nil }) { folder in
                    row(folder.name, "gearshape", .folder(folder.id)).contextMenu { FolderMenu(folder: folder) }
                }
                if navigator.place == .trash || navigator.count(.trash) > 0 { row("Eliminate di recente", "trash", .trash) }
            }
            if !navigator.tags.isEmpty {
                Section { TagCloud().selectionDisabled() } header: { tagHeader }
            }
        }
        .toolbar {
            ToolbarItem { NewFolderButton() }
        }
    }

    private var tagHeader: some View {
        HStack(spacing: 5) {
            Text("Tag")
            if (navigator.selectedTags?.count ?? 0) > 1 {
                Menu {
                    Picker("Note da mostrare", selection: Bindable(navigator).anyTag) {
                        Text("Tutti i selezionati").tag(false)
                        Text("Qualsiasi selezionato").tag(true)
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 3) {
                        Text(navigator.anyTag ? "Qualsiasi selezionato" : "Tutti i selezionati")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
                    }
                }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).foregroundStyle(.tint).fixedSize()
            }
        }
    }

    private func children(_ parent: UUID?) -> [Folder] { library.sortedFolders(parent) }

    private func row(_ title: String, _ icon: String, _ place: Place) -> some View {
        Label(title, systemImage: icon).badge(navigator.showCounts ? navigator.count(place) : 0).tag(place).listItemTint(theme.color)
    }

    private func drop(_ items: [String], on folder: UUID?) -> Bool { navigator.drop(items, on: folder) }
}

private struct NewFolderButton: View {
    @Environment(Navigator.self) private var navigator
    var body: some View {
        Button("Nuova cartella", systemImage: "folder.badge.plus") { navigator.dialog = .newFolder(parent: nil) }.help("Nuova cartella (⇧⌘N)")
    }
}

private struct FolderNode: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.theme) private var theme
    let folder: Folder
    @State private var expanded = true

    var body: some View {
        let children = navigator.library.sortedFolders(folder.id)
        if children.isEmpty { label } else {
            DisclosureGroup(isExpanded: $expanded) { ForEach(children) { FolderNode(folder: $0) } } label: { label }
        }
    }

    private var label: some View {
        Label(folder.name, systemImage: "folder")
            .badge(navigator.showCounts ? navigator.count(.folder(folder.id)) : 0)
            .tag(Place.folder(folder.id))
            .listItemTint(theme.color)
            .contextMenu { FolderMenu(folder: folder) }
            .draggable("folder:" + folder.id.uuidString)
            .dropDestination(for: String.self) { items, _ in navigator.drop(items, on: folder.id) }
    }
}

/// I tag come etichette affiancate, che vanno a capo quando la barra è stretta.
private struct TagCloud: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.theme) private var theme

    var body: some View {
        FlowLayout(spacing: 8) {
            chip("Tutti i tag", navigator.selectedTags?.isEmpty == true) { navigator.place = .tags([]) }
            ForEach(navigator.tags, id: \.self) { tag in
                chip("#" + tag, navigator.selectedTags?.contains(tag) == true) { navigator.toggleTag(tag) }
            }
        }.padding(.vertical, 2)
    }

    private func chip(_ title: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).lineLimit(1).foregroundStyle(on ? AnyShapeStyle(Color(nsColor: theme.onColor)) : AnyShapeStyle(.primary))
                .padding(.horizontal, 8).frame(height: 26)
                .background(on ? AnyShapeStyle(Color(nsColor: theme.selection)) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity, frames = frames(width, subviews)
        return CGSize(width: width.isFinite ? width : frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified), size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
        }
        return out
    }
}

struct FolderMenu: View {
    @Environment(Navigator.self) private var navigator
    let folder: Folder

    var body: some View {
        if folder.rule == nil {
            Button("Nuova sottocartella…") { navigator.dialog = .newFolder(parent: folder.id) }
            if folder.parent != nil { Button("Sposta al primo livello") { navigator.library.moveFolder(folder.id, into: nil) } }
        }
        Button(folder.rule == nil ? "Rinomina…" : "Modifica…") { navigator.dialog = .edit(folder) }
        Divider()
        Button("Elimina cartella…", role: .destructive) { navigator.dialog = .deleteFolder(folder) }
    }
}

extension Library {
    func sortedFolders(_ parent: UUID?) -> [Folder] {
        folders.filter { $0.parent == parent && $0.rule == nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension Navigator {
    func drop(_ items: [String], on folder: UUID?) -> Bool {
        var moved = false
        for item in items {
            if item.hasPrefix("folder:"), let id = UUID(uuidString: String(item.dropFirst(7))) {
                library.moveFolder(id, into: folder)
                moved = true
            } else if let id = UUID(uuidString: item) {
                library.move(selection.contains(id) ? selection : [id], to: folder)
                moved = true
            }
        }
        return moved
    }
}
