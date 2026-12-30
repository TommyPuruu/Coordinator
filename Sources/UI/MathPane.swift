import SwiftUI

/// Pagina matematica: si vede sempre composta. Un clic su un pezzo ne apre il testo, uscendo torna composto.
struct MathPane: View {
    let note: Note
    @State private var open = OpenPage<MathController>()
    static let margin = 32.0

    var body: some View {
        ZStack { MathNote(note: note, open: open).id(note.id) }
            .toolbar {
                if note.deleted == nil {
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItemGroup { MathWritingTools(open: open) }
                    if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
                    ToolbarItemGroup { MathTools(open: open) }
                }
            }
    }
}

private struct MathWritingTools: View {
    let open: OpenPage<MathController>
    @State private var showsSymbols = false
    @State private var linking = false

    var body: some View {
        Button("Formula", systemImage: "x.squareroot") { open.controller?.addFormula() }.help("Nuova formula (⌥⌘M)")
        Button("Simboli", systemImage: "sum") { showsSymbols = true }.help("Simboli e strutture")
            .popover(isPresented: $showsSymbols, arrowEdge: .bottom) { if let page = open.controller { SymbolPalette(page: page) } }
        Button("Grafico", systemImage: NoteIcon.graph.symbol) { open.controller?.addGraph() }.help("Nuovo grafico (⌥⌘G)")
        Menu("Collega", systemImage: "link") {
            Button("Collega un file…", systemImage: "doc.text.magnifyingglass") { linking = true }
            Button("Allega l'email scelta in Mail", systemImage: "envelope") { if let page = open.controller { MailBridge.attachSelection(page.library) { page.insert($0) } } }
        }
        .menuIndicator(.hidden).help("Collega un file o un'email")
        .popover(isPresented: Binding(get: { linking || open.controller?.isLinking == true }, set: { if !$0 { linking = false; open.controller?.isLinking = false } }), arrowEdge: .bottom) {
            if let page = open.controller { FilePicker(library: page.library, excluding: [page.noteID]) { linking = false; page.isLinking = false; page.insert($0) }.themed() }
        }
    }
}

private struct MathTools: View {
    @Environment(Navigator.self) private var navigator
    let open: OpenPage<MathController>

    var body: some View {
        if let note = navigator.library.note(open.id), let page = open.controller {
            ShareLink(item: MathPDF(document: note.document), preview: SharePreview(note.displayTitle)) { Label("Condividi", systemImage: "square.and.arrow.up") }
                .help("Condividi il PDF della pagina")
            Menu("Altro", systemImage: "ellipsis") {
                NoteActions(note: note, count: { page.blocks.count == 1 ? "1 blocco" : "\(page.blocks.count) blocchi" }) { page.finish() }
            }.menuIndicator(.hidden).help("Altre azioni sulla pagina")
        }
    }
}

private struct MathNote: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    let note: Note
    let open: OpenPage<MathController>
    @State private var controller: MathController?

    var body: some View {
        Group {
            if let controller {
                VStack(alignment: .leading, spacing: 0) {
                    NoteDate(note: note).frame(maxWidth: .infinity)
                    if note.deleted != nil { TrashBar(note: note).frame(maxWidth: .infinity) }
                    PageHeader(page: controller, note: note, isNew: controller.math.isBlank) { if controller.math.isBlank { controller.append() } }
                    GeometryReader { geo in
                        ScrollView {
                            MathBlocks(page: controller)
                                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                                .background { Below(page: controller) }
                        }
                        .onChange(of: look(geo.size.width), initial: true) { _, new in controller.look = new }
                    }
                }.disabled(note.deleted != nil)
            } else { Color.clear }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            let new = MathController(noteID: note.id, library: navigator.library)
            controller = new
            open.controller = new
            open.id = note.id
            navigator.page = new
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if let controller, let window = event.object as? NSWindow, window === controller.window { navigator.page = controller }
        }
        .background(WindowReader { controller?.window = $0 })
        .onChange(of: note.document) { controller?.sync(with: note.document) }
        .onChange(of: note.document.linkedFiles.map { navigator.library.note($0)?.displayTitle }) { controller?.refreshLinks() }
        .onDisappear {
            controller?.finish()
            if navigator.page === controller { navigator.page = nil }
        }
    }

    private func look(_ width: CGFloat) -> TypstSource.Look {
        TypstSource.Look(width: max(160, (width - MathPane.margin * 2).rounded(.down)), size: 13 * navigator.scale, text: colorScheme == .dark ? "#ffffff" : "#000000",
                         accent: theme.textColor.hex(colorScheme == .dark ? .darkAqua : .aqua))
    }
}

/// Lo spazio vuoto sotto i blocchi: un clic continua a scrivere da lì.
private struct Below: View {
    let page: MathController
    var body: some View {
        Color.clear.contentShape(.rect).onTapGesture {
            page.endEditing()
            page.append()
        }.accessibilityHidden(true)
    }
}

struct MathBlocks: View {
    let page: MathController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure = page.failure { Problem(text: failure) }
            ForEach(page.blocks) { block in
                Group {
                    if let graph = block.graph { GraphBlock(page: page, id: block.id, graph: graph) }
                    else { TextBlock(page: page, block: block) }
                }.contextMenu { BlockActions(page: page, block: block) }
            }
            if page.blocks.isEmpty, page.isEditable {
                Text("Scrivi qui. Con $ inizi una formula, con = un titolo.").foregroundStyle(.tertiary).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, MathPane.margin).padding(.bottom, 60)
    }
}

private struct TextBlock: View {
    let page: MathController
    let block: MathPage.Block
    @Environment(Navigator.self) private var navigator
    @State private var hovering = false

    private var key: String { MathController.key(block.id) }
    private var made: TypstEngine.Page? { page.pages[key] }
    private var isEditing: Bool { page.editing == block.id }
    /// Un testo senza segni di Typst si legge già mentre lo si scrive.
    private var needsPreview: Bool { block.text.contains { "$#*_`<@".contains($0) } || block.text.first.map { "=-+/".contains($0) } == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isEditing {
                MathEditor(page: page, block: block, size: page.look.size)
                    .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
                    .padding(.horizontal, -10)
            }
            if !isEditing || needsPreview { composed }
            if let problem = page.problems[key] { Problem(text: problem) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(hovering && !isEditing && page.isEditable ? 0.04 : 0), in: .rect(cornerRadius: 8).inset(by: -4))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { point in
            if let link = made?.links.first(where: { $0.0.contains(point) })?.1, !isEditing { navigator.open(Link(url: link.absoluteString, title: ""), newWindow: NSEvent.modifierFlags.contains(.command)) } else { page.begin(block.id) }
        }
        .accessibilityElement(children: isEditing ? .contain : .ignore)
        .accessibilityLabel(block.text)
        .accessibilityAddTraits(isEditing ? [] : .isButton)
        .accessibilityAction { page.begin(block.id) }
    }

    @ViewBuilder private var composed: some View {
        if let made, !made.isEmpty { TypstPicture(page: made).equatable() }
        else if !isEditing { Text(block.text).font(.system(size: page.look.size - 1, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(made == nil ? 6 : 1).padding(.vertical, 4).opacity(page.isReady ? 1 : 0) }
    }
}

struct Problem: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Un pezzo composto, disegnato in vettoriale.
struct TypstPicture: View, Equatable {
    let page: TypstEngine.Page
    nonisolated static func == (a: Self, b: Self) -> Bool { a.page.page === b.page.page }
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                cg.translateBy(x: 0, y: page.size.height + TypstSource.bleed * 2)
                cg.scaleBy(x: 1, y: -1)
                page.page.draw(with: .mediaBox, to: cg)
            }
        }
        .frame(width: page.size.width, height: page.size.height + TypstSource.bleed * 2).padding(.vertical, -TypstSource.bleed)
    }
}

private struct BlockActions: View {
    let page: MathController
    let block: MathPage.Block

    var body: some View {
        if page.isEditable {
            if block.graph == nil { Button("Modifica", systemImage: "pencil") { page.begin(block.id) } }
            Button("Duplica", systemImage: "plus.square.on.square") { page.duplicate(block.id) }
            Button("Copia come Typst", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(block.source, forType: .string)
            }
            Divider()
            Button("Sposta su", systemImage: "arrow.up") { page.shift(block.id, by: -1) }.disabled(page.blocks.first?.id == block.id)
            Button("Sposta giù", systemImage: "arrow.down") { page.shift(block.id, by: 1) }.disabled(page.blocks.last?.id == block.id)
            Divider()
            Button("Elimina", systemImage: "trash", role: .destructive) { page.remove(block.id) }
        }
    }
}

/// Simboli e strutture da inserire con un clic.
struct SymbolPalette: View {
    let page: MathController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(MathSymbol.groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.name).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: group.wide ? 88 : 36), spacing: 4)], alignment: .leading, spacing: 4) {
                            ForEach(group.symbols) { symbol in SymbolButton(symbol: symbol, wide: group.wide) { page.insert(symbol) } }
                        }
                    }
                }
            }.padding(12)
        }.frame(width: 304, height: 380)
    }
}

private struct SymbolButton: View {
    let symbol: MathSymbol
    let wide: Bool
    let run: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: run) {
            Text(symbol.label).font(wide ? .system(size: 12) : .system(size: 15, design: .serif)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: wide ? 26 : 32)
                .background(.quaternary.opacity(hovering ? 1 : 0.4), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(symbol.name).accessibilityLabel(symbol.name)
    }
}

extension NSColor {
    /// "#rrggbb" nell'aspetto indicato.
    func hex(_ name: NSAppearance.Name) -> String {
        var out = "#808080"
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            if let c = usingColorSpace(.sRGB) { out = String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())) }
        }
        return out
    }
}
