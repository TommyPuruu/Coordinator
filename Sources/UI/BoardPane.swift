import SwiftUI

/// Pagina di una bacheca: titolo e descrizione, poi le attività come colonne, elenco o calendario.
struct BoardPane: View {
    let note: Note
    @State private var open = OpenPage<BoardController>()

    var body: some View {
        ZStack { BoardPage(note: note, open: open).id(note.id) }
            .toolbar {
                if note.deleted == nil {
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItem { BoardLayoutPicker(open: open) }
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItem { NewCardButton(open: open) }
                    ToolbarItem { BoardFilterMenu(open: open) }
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItemGroup { BoardTools(open: open) }
                }
            }
    }
}

private struct BoardLayoutPicker: View {
    let open: OpenPage<BoardController>
    var body: some View {
        Picker("Vista", selection: Binding(get: { open.controller?.options.layout ?? .board }, set: { open.controller?.options.layout = $0 })) {
            ForEach(BoardOptions.Layout.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).help($0.label) }
        }.pickerStyle(.segmented).labelStyle(.iconOnly).help("Bacheca, elenco o calendario")
    }
}

private struct NewCardButton: View {
    let open: OpenPage<BoardController>
    var body: some View { Button("Nuova attività", systemImage: "plus") { open.controller?.startDraft() }.help("Nuova attività (⌘↩)") }
}

private struct BoardFilterMenu: View {
    let open: OpenPage<BoardController>
    var body: some View {
        let active = open.controller?.options.isFiltering == true
        Menu("Filtra e ordina", systemImage: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { if let board = open.controller { BoardFilters(board: board) } }
            .menuIndicator(.hidden).help(active ? "Filtri attivi" : "Filtra e ordina")
    }
}

private struct BoardTools: View {
    @Environment(Navigator.self) private var navigator
    let open: OpenPage<BoardController>

    var body: some View {
        if let note = navigator.library.note(open.id), let board = open.controller {
            ShareLink(item: Markdown.export(note.document), subject: Text(note.displayTitle)) { Label("Condividi", systemImage: "square.and.arrow.up") }
                .help("Condividi il testo della bacheca")
            Menu("Altro", systemImage: "ellipsis") {
                NoteActions(note: note, find: { board.isSearching = true }, count: { board.board.cards.count == 1 ? "1 attività" : "\(board.board.cards.count) attività" }) { board.finish() }
            }.menuIndicator(.hidden).help("Altre azioni sulla bacheca")
        }
    }
}

private struct BoardPage: View {
    @Environment(Navigator.self) private var navigator
    let note: Note
    let open: OpenPage<BoardController>
    @State private var controller: BoardController?

    var body: some View {
        Group {
            if let controller {
                VStack(alignment: .leading, spacing: 0) {
                    NoteDate(note: note).frame(maxWidth: .infinity)
                    if note.deleted != nil { TrashBar(note: note).frame(maxWidth: .infinity) }
                    PageHeader(page: controller, note: note, isNew: controller.board.cards.isEmpty)
                    if controller.isSearching { BoardSearch(board: controller) }
                    switch controller.options.layout {
                    case .board: BoardColumns(board: controller)
                    case .list: BoardList(board: controller)
                    case .calendar: BoardCalendar(board: controller)
                    }
                }.disabled(note.deleted != nil)
            } else { Color.clear }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            let new = BoardController(noteID: note.id, library: navigator.library)
            controller = new
            open.controller = new
            open.id = note.id
            navigator.page = new
            // Il riquadro ha bisogno dell'attività già disegnata.
            if let card = navigator.pendingCard { navigator.pendingCard = nil; Task { new.reveal(card) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if let controller, let window = event.object as? NSWindow, window === controller.window { navigator.page = controller }
        }
        .background(WindowReader { controller?.window = $0 })
        .onChange(of: note.document) { controller?.sync(with: note.document) }
        .onDisappear {
            controller?.finish()
            if navigator.page === controller { navigator.page = nil }
        }
    }
}

private struct BoardSearch: View {
    @Bindable var board: BoardController
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Trova nella bacheca", text: $board.search).textFieldStyle(.plain).focused($focused)
            Text(board.cards.count == 1 ? "1 attività" : "\(board.cards.count) attività").foregroundStyle(.secondary).font(.callout)
            Button("Fine") { board.isSearching = false }.controlSize(.small).keyboardShortcut(.cancelAction).tint(nil)
        }
        .padding(.horizontal, 10).frame(height: 30).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        .padding(.horizontal, 32).padding(.bottom, 12)
        .onAppear { focused = true }
    }
}

/// Contenuto del menu Filtra e ordina.
struct BoardFilters: View {
    @Bindable var board: BoardController

    var body: some View {
        Picker("Ordina per", selection: $board.options.sort) {
            Text("Ordine manuale").tag(BoardOptions.Sort.manual)
            Text("Scadenza").tag(BoardOptions.Sort.due)
            Text("Titolo").tag(BoardOptions.Sort.title)
            ForEach(board.board.groups.filter { !$0.tags.isEmpty }) { Text($0.name).tag(BoardOptions.Sort.group($0.id)) }
        }.pickerStyle(.menu)
        Divider()
        Section("Mostra solo") {
            ForEach(board.board.groups.filter { !$0.tags.isEmpty }) { group in
                Menu(group.name) {
                    ForEach(group.tags) { tag in
                        Toggle(isOn: Binding(get: { board.options.filter.contains(tag.id) }, set: { _ in board.options.filter.formSymmetricDifference([tag.id]) })) { TagName(tag: tag) }
                    }
                }
            }
        }
        Toggle("Nascondi le completate", isOn: $board.options.hideDone)
        Divider()
        Button("Togli i filtri") { board.options.filter = []; board.options.hideDone = false }.disabled(!board.options.isFiltering)
    }
}

/// Nome con il pallino del colore, per i menu.
struct TagName: View {
    let tag: Board.Label
    var body: some View { MenuLabel(title: tag.name, image: .dot(tag.tint.nsColor)) }
}

/// Nome di uno stato con la sua icona a colori, per i menu.
struct StateName: View {
    let state: Board.Label
    var body: some View { MenuLabel(title: state.name, image: .symbol(state.symbol, state.tint.nsColor)) }
}

/// Voce di menu con un'immagine a colori. Da macOS 27 i menu nascondono le immagini se non si chiede di mostrarle.
struct MenuLabel: View {
    let title: String
    let image: NSImage
    var body: some View { Label { Text(title) } icon: { Image(nsImage: image) }.labelStyle(.titleAndIcon) }
}

extension NSImage {
    static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in color.setFill(); NSBezierPath(ovalIn: rect).fill(); return true }
    }
    /// Il disegno avviene al momento, così il colore segue l'aspetto chiaro o scuro.
    static func symbol(_ name: String, _ color: NSColor, size: NSSize = NSSize(width: 18, height: 16)) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size.height * 0.81, weight: .regular)) else { return false }
            let scale = min(1, rect.width / symbol.size.width, rect.height / symbol.size.height), fit = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: NSRect(x: rect.midX - fit.width / 2, y: rect.midY - fit.height / 2, width: fit.width, height: fit.height))
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

extension Board.Tint {
    var nsColor: NSColor {
        switch self {
        case .gray: .systemGray
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        }
    }
    var color: Color { Color(nsColor: nsColor) }
    /// Per i simboli sopra il colore pieno.
    var onColor: NSColor { self == .yellow || self == .mint ? NSColor(white: 0.12, alpha: 1) : .white }
}

/// Etichetta di un tag: fondo leggero della sua tinta, testo normale, così si legge in chiaro e in scuro.
struct TagChip: View {
    let tag: Board.Label
    var body: some View {
        Text(tag.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 7).frame(height: 19)
            .background(tag.tint.color.opacity(0.24), in: .rect(cornerRadius: 5))
    }
}

/// Attività creata da una regola per le email: data e ora vanno controllate.
struct ReviewLabel: View {
    var body: some View { Label("Da controllare", systemImage: "envelope.badge").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange) }
}

struct DueLabel: View {
    let due: Date
    let late: Bool
    var clock: String?

    var body: some View {
        HStack(spacing: 3) {
            if late { Image(systemName: "exclamationmark.circle").accessibilityLabel("Scaduta") }
            Text(Self.text(due) + (clock.map { ", " + $0 } ?? ""))
        }.font(.system(size: 11)).foregroundStyle(late ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }

    static func text(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current, locale = Locale(identifier: "it_IT")
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day {
        case -1: return "Ieri"
        case 0: return "Oggi"
        case 1: return "Domani"
        default: break
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(sameYear ? .dateTime.day().month(.abbreviated).locale(locale) : .dateTime.day().month(.abbreviated).year().locale(locale))
    }
}
