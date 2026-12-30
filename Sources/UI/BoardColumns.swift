import SwiftUI

/// Le colonne affiancate. Se non entrano tutte, si scorrono in orizzontale.
struct BoardColumns: View {
    let board: BoardController
    @FocusState private var focused: Bool

    var body: some View {
        let states = board.board.states
        GeometryReader { geo in
            let width = min(340, max(200, (geo.size.width - 64 - 40 - CGFloat(states.count) * 14) / CGFloat(max(1, states.count))))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(states) { state in
                        BoardColumn(board: board, state: state, focus: { focused = true }).frame(width: width)
                    }
                    Button("Nuovo stato", systemImage: "plus") { board.addState() }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(.rect)
                        .help("Aggiungi uno stato")
                }
                .frame(height: geo.size.height, alignment: .top)
                .padding(.horizontal, 32)
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .boardDragArea(board)
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(phases: .down) { key in press(key) }
        .onAppear { if !board.title.isEmpty { focused = true } }
        .onChange(of: board.opened) { if board.opened == nil { focused = true } }
        .onChange(of: board.draft) { if board.draft == nil { focused = true } }
    }

    private func press(_ key: KeyPress) -> KeyPress.Result {
        if key.key == .escape, board.drag.item != nil { board.drag.cancel(); return .handled }
        guard key.modifiers.isDisjoint(with: [.command, .control, .option]), board.renaming == nil, board.draft == nil, focused else { return .ignored }
        switch key.key {
        case .upArrow: board.select(0, -1)
        case .downArrow: board.select(0, 1)
        case .leftArrow: board.select(-1, 0)
        case .rightArrow: board.select(1, 0)
        case .return, .space:
            guard board.selected != nil else { return .ignored }
            board.opened = board.selected
        case .delete, .deleteForward:
            guard let id = board.selected else { return .ignored }
            board.remove(id)
        case .escape: board.selected = nil
        default: return .ignored
        }
        return .handled
    }
}

private struct BoardColumn: View {
    let board: BoardController
    let state: Board.Label
    let focus: () -> Void
    @State private var receiving = false

    var body: some View {
        let cards = board.cards(in: state.id), target = board.drag.target, atEnd = target == .card(state: state.id, before: nil)
        VStack(alignment: .leading, spacing: 10) {
            ColumnTitle(board: board, state: state, count: cards.count)
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(cards) { card in
                            CardView(board: board, card: card, focus: focus)
                                .dropDestination(for: DroppedLink.self) { items, _ in drop(items) { board.attach($0, to: card.id) } }
                                .overlay(alignment: .top) { if target == .card(state: state.id, before: card.id) { line.offset(y: -5) } }
                                .overlay(alignment: .bottom) { if atEnd, card.id == cards.last?.id { line.offset(y: 5) } }
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BoardDrag.space)) } action: { board.drag.cards[card.id] = $0 }
                                .id(card.id)
                        }
                        if cards.isEmpty, atEnd { line }
                        if board.draft?.state == state.id, board.draft?.due == nil { DraftCard(board: board).id("bozza") }
                    }.padding(.horizontal, 2).padding(.top, 5).padding(.bottom, 24)
                }
                .scrollIndicators(.automatic)
                .onChange(of: board.draft) { if board.draft?.state == state.id { scroll.scrollTo("bozza", anchor: .bottom) } }
                .onChange(of: board.selected) { if let id = board.selected, cards.contains(where: { $0.id == id }) { scroll.scrollTo(id) } }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(.rect)
        .dropDestination(for: DroppedLink.self) { items, _ in drop(items) { board.add($0, in: state.id) } } isTargeted: { receiving = $0 }
        .background(.tint.opacity(receiving ? 0.1 : 0), in: .rect(cornerRadius: 10))
        .onTapGesture { board.selected = nil; focus() }
        .opacity(board.drag.item == .state(state.id) ? 0.35 : 1)
        .overlay(alignment: .leading) { if target == .column(state.id, after: false) { columnLine.offset(x: -8) } }
        .overlay(alignment: .trailing) { if target == .column(state.id, after: true) { columnLine.offset(x: 8) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BoardDrag.space)) } action: { board.drag.columns[state.id] = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("\(state.name), \(cards.count) attività")
    }

    /// Note trascinate dall'elenco o email da Mail.
    private func drop(_ items: [DroppedLink], _ use: (Link) -> Void) -> Bool {
        let links = items.compactMap { $0.link(in: board.library) }.filter { $0.file != board.noteID }
        links.forEach(use)
        return !links.isEmpty
    }

    private var line: some View { Capsule().fill(.tint).frame(height: 2).frame(maxWidth: .infinity) }
    private var columnLine: some View { Capsule().fill(.tint).frame(width: 2) }
}

private struct ColumnTitle: View {
    let board: BoardController
    let state: Board.Label
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Button { board.choosingIcon = state.id } label: {
                Image(systemName: state.symbol).foregroundStyle(state.tint.color).font(.system(size: 13, weight: .semibold)).frame(minWidth: 16).contentShape(.rect)
            }
            .buttonStyle(.plain).help("Icona e colore").accessibilityLabel("Icona e colore di \(state.name)").accessibilityValue(state.step.label)
            .popover(isPresented: Binding(get: { board.choosingIcon == state.id }, set: { if !$0, board.choosingIcon == state.id { board.choosingIcon = nil } }), arrowEdge: .bottom) {
                IconPicker(icon: Binding(get: { board.board.state(state.id)?.stateIcon }, set: { new in board.edit { $0.updateState(state.id) { $0.icon = new?.rawValue } } }), color: .constant(nil),
                           tint: Binding(get: { board.board.state(state.id)?.tint ?? .gray }, set: { new in board.edit { $0.updateState(state.id) { $0.tint = new } } }), removeTitle: "Usa l'icona predefinita").themed()
            }
            if board.renaming == state.id {
                NameField(name: state.name, font: .preferredFont(forTextStyle: .headline)) { name in
                    board.edit { $0.updateState(state.id) { $0.name = name } }
                    board.renaming = nil
                } cancel: { board.renaming = nil }
            } else {
                Text(state.name).font(.headline).lineLimit(1).onTapGesture(count: 2) { board.renaming = state.id }
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit().accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Menu("Opzioni di \(state.name)", systemImage: "ellipsis") { StateMenu(board: board, state: state) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).labelStyle(.iconOnly).foregroundStyle(.secondary).fixedSize()
                .frame(width: 22, height: 22)
            Button("Nuova attività in \(state.name)", systemImage: "plus") { board.startDraft(in: state.id) }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect)
                .help("Nuova attività")
        }
        .frame(height: 26).contentShape(.rect)
        .boardDraggable(board, .state(state.id))
        .contextMenu { StateMenu(board: board, state: state) }
    }
}

private struct StateMenu: View {
    let board: BoardController
    let state: Board.Label

    var body: some View {
        let states = board.board.states, i = states.firstIndex { $0.id == state.id } ?? 0, count = board.board.cards(in: state.id).count
        Button("Rinomina") { board.renaming = state.id }
        TintMenu(tint: state.tint) { tint in board.edit { $0.updateState(state.id) { $0.tint = tint } } }
        Button("Icona…") { board.choosingIcon = state.id }
        // Decide solo se le attività di questa colonna sono completate; l'icona si sceglie a parte.
        Picker("Conta come", selection: Binding(get: { state.step }, set: { step in board.edit { $0.updateState(state.id) { $0.step = step } } })) {
            ForEach(Board.Phase.allCases, id: \.self) { Text($0.label) }
        }.pickerStyle(.menu)
        Divider()
        Button("Sposta a sinistra") { board.edit { $0.moveState(state.id, by: -1) } }.disabled(i == 0)
        Button("Sposta a destra") { board.edit { $0.moveState(state.id, by: 1) } }.disabled(i == states.count - 1)
        Divider()
        if count == 0 || states.count == 1 {
            Button("Elimina stato", role: .destructive) { if let other = states.first(where: { $0.id != state.id }) { board.edit { $0.removeState(state.id, movingTo: other.id) } } }.disabled(states.count == 1)
        } else {
            Menu("Elimina stato e sposta \(count) attività in") {
                ForEach(states.filter { $0.id != state.id }) { other in Button { board.edit { $0.removeState(state.id, movingTo: other.id) } } label: { StateName(state: other) } }
            }
        }
    }
}

struct TintMenu: View {
    let tint: Board.Tint
    let choose: (Board.Tint) -> Void
    var body: some View {
        Menu("Colore") {
            ForEach(Board.Tint.allCases, id: \.self) { t in
                Toggle(isOn: Binding(get: { t == tint }, set: { _ in choose(t) })) { MenuLabel(title: t.label, image: .dot(t.nsColor)) }
            }
        }
    }
}

/// Campo per rinominare sul posto: Invio o un clic altrove confermano, Esc annulla.
struct NameField: NSViewRepresentable {
    let name: String
    var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let save: (String) -> Void
    let cancel: () -> Void

    /// Prende il cursore da sé: con `@FocusState`, dopo un doppio clic, finiva al titolo della pagina
    /// e il campo restava aperto sopra la colonna, che non si poteva più trascinare.
    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var field: NameField
        private var finished = false
        init(_ field: NameField) { self.field = field }

        func controlTextDidEndEditing(_ note: Notification) {
            guard !finished, let text = note.object as? NSTextField else { return }
            finished = true
            let clean = text.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            clean.isEmpty ? field.cancel() : field.save(clean)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.cancelOperation) else { return false }
            finished = true
            field.cancel()
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: name)
        field.delegate = context.coordinator
        field.placeholderString = "Nome"
        field.font = font
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.setAccessibilityLabel("Nome")
        return field
    }

    func updateNSView(_ field: Field, context: Context) { context.coordinator.field = self }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width.map { min($0, 10_000) } ?? 120, height: nsView.intrinsicContentSize.height)
    }
}

struct CardView: View {
    let board: BoardController
    let card: Board.Card
    var focus: () -> Void = {}
    var body: some View { CardFace(board: board, card: card).cardActions(board, card, focus: focus) }
}

/// Aspetto di un'attività nella colonna.
struct CardFace: View {
    let board: BoardController
    let card: Board.Card
    @Environment(\.theme) private var theme

    var body: some View {
        let labels = board.board.labels(card), done = board.board.isDone(card), selected = board.selected == card.id
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let icon = card.cardIcon { Image(systemName: icon.symbol).foregroundStyle((card.iconColor.flatMap(Theme.init) ?? theme).color).accessibilityHidden(true) }
                Text(card.title.isEmpty ? "Senza titolo" : card.title).font(.system(size: 13, weight: .medium)).foregroundStyle(done ? .secondary : .primary).lineLimit(3)
                Spacer(minLength: 0)
            }
            if card.review { ReviewLabel() }
            if card.due != nil || !card.notes.isEmpty {
                HStack(spacing: 6) {
                    if let due = card.due { DueLabel(due: due, late: board.board.isOverdue(card), clock: card.clock) }
                    if !card.notes.isEmpty { Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityLabel("Con note") }
                }
            }
            if !labels.isEmpty { FlowLayout(spacing: 5) { ForEach(labels) { TagChip(tag: $0) } } }
            ForEach(card.links.prefix(3)) { LinkLabel(link: $0, small: true) }
            if card.links.count > 3 { Text("Altri \(card.links.count - 3)").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: selected ? 2 : 1) }
        .contentShape(.rect(cornerRadius: 10))
    }
}

extension View {
    /// Comportamento comune di un'attività in tutte le viste: clic, menu, trascinamento e riquadro.
    @ViewBuilder func cardActions(_ board: BoardController, _ card: Board.Card, draggable: Bool = true, focus: @escaping () -> Void = {}) -> some View {
        let view = opacity(board.drag.item == .card(card.id) ? 0.35 : 1).onTapGesture { focus(); board.selected = card.id; board.opened = card.id }
            .contextMenu { CardMenu(board: board, card: card) }
            .cardPopover(board, card)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(board.selected == card.id ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { board.selected = card.id; board.opened = card.id }
        if draggable { view.boardDraggable(board, .card(card.id)) } else { view }
    }

    func cardPopover(_ board: BoardController, _ card: Board.Card) -> some View {
        popover(isPresented: Binding(get: { board.opened == card.id }, set: { if !$0, board.opened == card.id { board.opened = nil } }), arrowEdge: .trailing) {
            CardEditor(board: board, id: card.id).themed()
        }
    }
}

struct CardMenu: View {
    let board: BoardController
    let card: Board.Card

    var body: some View {
        Button("Apri") { board.selected = card.id; board.opened = card.id }
        Menu("Sposta in") {
            ForEach(board.board.states) { state in
                Toggle(isOn: Binding(get: { card.state == state.id }, set: { _ in board.edit { $0.move(card.id, to: state.id) } })) { StateName(state: state) }
            }
        }
        ForEach(board.board.groups.filter { !$0.tags.isEmpty }) { group in
            Menu(group.name) {
                ForEach(group.tags) { tag in
                    Toggle(isOn: Binding(get: { card.tags.contains(tag.id) }, set: { _ in board.edit { $0.toggle(tag.id, on: card.id) } })) { TagName(tag: tag) }
                }
            }
        }
        Divider()
        Button("Duplica") { board.duplicate(card.id) }
        Button("Elimina", role: .destructive) { board.remove(card.id) }
    }
}

/// Attività nuova: si scrive il titolo e Invio ne prepara un'altra. Lasciata vuota sparisce.
struct DraftCard: View {
    @Bindable var board: BoardController
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Nuova attività", text: Binding(get: { board.draft?.text ?? "" }, set: { board.draft?.text = $0 }))
            .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).focused($focused)
            .padding(10)
            .background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2) }
            .onAppear { focused = true }
            .onSubmit { board.commitDraft(again: true); focused = true }
            .onExitCommand { board.draft = nil }
            .onChange(of: focused) { if !focused { Task { if !focused { board.commitDraft() } } } }
    }
}
