import SwiftUI

/// Un grafico nella pagina: il piano da esplorare e sotto le sue funzioni, che si modificano sul posto.
struct GraphBlock: View {
    let page: MathController
    let id: UUID
    let graph: GraphDocument
    /// Funzione che si sta scrivendo.
    @State private var editing: UUID?
    /// Inquadratura durante il gesto. Si salva quando ci si ferma.
    @State private var live: GraphWindow?
    @State private var fitted: GraphWindow?
    @State private var notes: [GraphScene.Note] = []
    @State private var hovering = false
    static let height = 320.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in plot(geo.size) }.frame(height: Self.height)
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(graph.items.enumerated()), id: \.element.id) { i, item in
                    GraphRow(page: page, graph: id, item: item, note: notes.indices.contains(i) ? notes[i] : .none, editing: $editing)
                }
                if page.isEditable {
                    Button { add() } label: { Label("Aggiungi una funzione", systemImage: "plus").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28).contentShape(.rect) }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 12).padding(.vertical, 6)
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.14)) }
        .padding(.vertical, 4)
        .onAppear { if page.newGraph == id { page.newGraph = nil; add() } }
    }

    private func plot(_ size: CGSize) -> some View {
        let shown = live ?? (graph.moved ? graph.window(in: size) : fitted ?? graph.window)
        return GraphPlot(document: graph, window: Binding(get: { shown }, set: { live = $0 }), interactive: page.isEditable) { notes = $0 }
            .overlay(alignment: .topTrailing) { if hovering, page.isEditable { controls(shown, size).padding(8) } }
            .onHover { hovering = $0 }
            .task(id: live) {
                guard let live, (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
                page.editGraph(id, undoable: false) { $0.window = live; $0.aspect = size.height / max(size.width, 1); $0.moved = true }
                self.live = nil
            }
            .task(id: Frame(texts: graph.moved ? [] : graph.items.filter { !$0.hidden && $0.slider == nil }.map(\.text), pi: graph.piAxis, size: size)) {
                guard !graph.moved, size.width > 40 else { return }
                let found = await GraphEngine.fitted(graph, size: size)
                if !Task.isCancelled { fitted = found }
            }
    }

    /// Con i cursori l'inquadratura resta ferma, altrimenti il piano si muoverebbe insieme alla curva.
    private struct Frame: Equatable { var texts: [String]; var pi: Bool; var size: CGSize }

    private func controls(_ window: GraphWindow, _ size: CGSize) -> some View {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return HStack(spacing: 2) {
            Group {
                Button("Riduci", systemImage: "minus") { live = window.zoomed(1 / 1.5, at: center, size) }
                Button("Ingrandisci", systemImage: "plus") { live = window.zoomed(1.5, at: center, size) }
                Button("Adatta", systemImage: "arrow.down.right.and.arrow.up.left") { page.editGraph(id, undoable: false) { $0.moved = false } }.disabled(!graph.moved)
                Menu("Opzioni", systemImage: "ellipsis") {
                    Toggle("Griglia", isOn: option(\.grid))
                    Toggle("Punti notevoli", isOn: option(\.points))
                    Toggle("Asse x in multipli di π", isOn: option(\.piAxis))
                    Divider()
                    Button("Elimina grafico", role: .destructive) { page.remove(id) }
                }.menuIndicator(.hidden)
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).menuStyle(.button).frame(width: 26, height: 24).contentShape(.rect)
        }
        .padding(.horizontal, 4).background(.regularMaterial, in: .capsule)
        .help("Trascina per spostare. Pizzica, oppure ⌘ e scorri, per ingrandire.")
    }

    private func option(_ path: WritableKeyPath<GraphDocument, Bool>) -> Binding<Bool> {
        Binding(get: { graph[keyPath: path] }, set: { new in page.editGraph(id) { $0[keyPath: path] = new } })
    }

    private func add() {
        if let empty = graph.items.first(where: { $0.text.isEmpty }) { editing = empty.id; return }
        var item = GraphItem("")
        while graph.items.contains(where: { $0.color == item.color }), item.color < 7 { item.color += 1 }
        page.editGraph(id, undoable: false) { $0.items.append(item) }
        editing = item.id
    }
}

extension GraphItem {
    /// Nome e valore, se la riga è una costante scritta come numero: `a = 2`.
    var slider: (name: String, value: Double)? {
        guard case .constant(let name, let e)? = try? GraphParser.parse(text) else { return nil }
        switch e {
        case .num(let v): return (name, v)
        case .neg(.num(let v)): return (name, -v)
        default: return nil
        }
    }
}

private struct GraphRow: View {
    let page: MathController
    let graph: UUID
    let item: GraphItem
    let note: GraphScene.Note
    @Binding var editing: UUID?
    @State private var hovering = false

    private var made: TypstEngine.Page? { page.pages[MathController.key(graph, item.id)] }

    var body: some View {
        HStack(spacing: 10) {
            Button { edit { $0.hidden.toggle() } } label: {
                Circle().fill(item.hidden ? .clear : GraphPalette.color(item.color)).stroke(GraphPalette.color(item.color), lineWidth: 1.5).frame(width: 11, height: 11).padding(4).contentShape(.circle)
            }.buttonStyle(.plain).help(item.hidden ? "Mostra" : "Nascondi").accessibilityLabel(item.hidden ? "Mostra" : "Nascondi")
            if editing == item.id {
                FormulaField(text: item.text) { new in edit("riga-\(item.id)") { $0.text = new } } done: { finish($0) }
            } else {
                Group {
                    // Il pezzo composto è largo quanto la pagina: qui serve solo la parte scritta.
                    if let made, !made.isEmpty { TypstPicture(page: made).equatable().frame(minWidth: 0, maxWidth: item.slider == nil ? .infinity : 70, alignment: .leading).clipped() }
                    else { Text(item.text.isEmpty ? "y = f(x)" : item.text).font(.system(size: 13, design: .monospaced)).foregroundStyle(item.text.isEmpty ? .tertiary : .primary).lineLimit(1) }
                }
                .opacity(!page.isReady ? 0 : item.hidden ? 0.45 : 1)
                .frame(maxWidth: item.slider == nil ? .infinity : nil, alignment: .leading).contentShape(.rect)
                .onTapGesture { if page.isEditable { editing = item.id } }
                .accessibilityElement(children: .ignore).accessibilityLabel(item.text).accessibilityAddTraits(.isButton).accessibilityAction { editing = item.id }
            }
            if let slider = item.slider, editing != item.id { cursor(slider) }
            switch note {
            case .none: EmptyView()
            case .value(let v): Text(GraphText.value(v)).monospacedDigit().foregroundStyle(.secondary)
            case .error(let text): if editing != item.id || !item.text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(text) }
            }
            if page.isEditable {
                Button("Togli", systemImage: "xmark") { remove() }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).font(.system(size: 10, weight: .semibold)).opacity(hovering ? 1 : 0.001).help("Togli la funzione")
            }
        }
        .frame(minHeight: 30)
        .onHover { hovering = $0 }
        .contextMenu {
            Picker("Colore", selection: Binding(get: { item.color }, set: { new in edit { $0.color = new } })) {
                ForEach(GraphPalette.names.indices, id: \.self) { i in MenuLabel(title: GraphPalette.names[i], image: .dot(NSColor(GraphPalette.color(i)))).tag(i) }
            }.pickerStyle(.inline)
            Divider()
            Button("Togli la funzione", role: .destructive) { remove() }
        }
    }

    private func cursor(_ slider: (name: String, value: Double)) -> some View {
        let low = min(item.low, slider.value), high = max(item.high, slider.value)
        return Slider(value: Binding(get: { slider.value }, set: { new in
            // Passi di un centesimo dell'intervallo, così il numero resta corto.
            let step = pow(10, floor(log10(max(high - low, 1e-9)))) / 100, round = (new / step).rounded() * step
            edit("cursore-\(item.id)") { $0.text = "\(slider.name) = " + String(format: "%.\(max(0, Int(-log10(step).rounded())))f", round) }
        }), in: low...max(high, low + 1e-6)).controlSize(.small).accessibilityLabel(slider.name).disabled(!page.isEditable)
    }

    private func edit(_ key: String? = nil, _ work: (inout GraphItem) -> Void) {
        page.editGraph(graph, key) { g in if let i = g.items.firstIndex(where: { $0.id == item.id }) { work(&g.items[i]) } }
    }

    private func remove() {
        editing = nil
        page.editGraph(graph) { $0.items.removeAll { $0.id == item.id } }
    }

    private func finish(_ end: FormulaField.End) {
        guard editing == item.id else { return }
        editing = nil
        if item.text.trimmingCharacters(in: .whitespaces).isEmpty {
            page.editGraph(graph, undoable: false) { $0.items.removeAll { $0.id == item.id } }
            return
        }
        // Le lettere senza un valore diventano costanti con il cursore.
        var next: UUID?
        page.editGraph(graph, "riga-\(item.id)") { g in
            g.addSliders()
            guard end == .next, item.slider == nil else { return }
            var new = GraphItem("")
            while g.items.contains(where: { $0.color == new.color }), new.color < 7 { new.color += 1 }
            g.items.insert(new, at: (g.items.firstIndex { $0.id == item.id } ?? g.items.count - 1) + 1)
            next = new.id
        }
        if let next { editing = next }
    }
}

/// Campo di una funzione: si aggiorna mentre si scrive, Invio passa alla riga sotto. Prende il cursore da sé, come `NameField`.
struct FormulaField: NSViewRepresentable {
    enum End { case next, leave }
    let text: String
    let change: (String) -> Void
    let done: (End) -> Void

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var field: FormulaField
        private var finished = false
        init(_ field: FormulaField) { self.field = field }

        func controlTextDidChange(_ note: Notification) { if let text = note.object as? NSTextField { field.change(text.stringValue) } }
        func controlTextDidEndEditing(_ note: Notification) {
            guard !finished else { return }
            finished = true
            let movement = note.userInfo?["NSTextMovement"] as? Int
            field.done(movement == NSReturnTextMovement ? .next : .leave)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.cancelOperation) else { return false }
            finished = true
            field.done(.leave)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NameField.Field {
        let field = NameField.Field(string: text)
        field.delegate = context.coordinator
        field.placeholderString = "Per esempio x^2 - 1, sin(x), a = 2"
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.setAccessibilityLabel("Funzione")
        return field
    }

    func updateNSView(_ field: NameField.Field, context: Context) {
        context.coordinator.field = self
        if field.stringValue != text { field.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NameField.Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width.map { min($0, 10_000) } ?? 200, height: nsView.intrinsicContentSize.height)
    }
}
