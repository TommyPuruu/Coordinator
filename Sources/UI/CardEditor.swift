import SwiftUI

/// Riquadro di un'attività: titolo, stato, tag, scadenza e note. Le modifiche valgono subito.
struct CardEditor: View {
    let board: BoardController
    let id: UUID
    @Environment(\.theme) private var theme
    @Environment(Services.self) private var services: Services?
    @State private var choosing = false
    @State private var naming = false
    @State private var linking = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        if let card = board.board.card(id) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { choosing = true } label: {
                        Image(systemName: card.cardIcon?.symbol ?? "face.smiling").font(.system(size: 16))
                            .foregroundStyle(card.cardIcon == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle((card.iconColor.flatMap(Theme.init) ?? theme).color))
                            .frame(width: 22).contentShape(.rect)
                    }
                    .buttonStyle(.plain).help("Icona").accessibilityLabel("Icona")
                    .popover(isPresented: $choosing, arrowEdge: .bottom) {
                        IconPicker(icon: Binding(get: { board.board.card(id)?.cardIcon }, set: { new in edit { $0.icon = new?.rawValue } }),
                                   color: Binding(get: { board.board.card(id)?.iconColor.flatMap(Theme.init) }, set: { new in edit { $0.iconColor = new?.rawValue } }))
                    }
                    TextField("Titolo", text: text(\.title), axis: .vertical).textFieldStyle(.plain).font(.system(size: 15, weight: .semibold)).lineLimit(1...4).focused($titleFocused)
                }
                if card.review {
                    HStack(alignment: .firstTextBaseline) {
                        ReviewLabel()
                        Text("Creata da un'email").font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("Va bene") { edit { $0.review = false } }.controlSize(.small).tint(nil)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    row("Stato") {
                        Menu {
                            ForEach(board.board.states) { state in
                                Toggle(isOn: Binding(get: { card.state == state.id }, set: { _ in board.edit { $0.move(id, to: state.id) } })) { StateName(state: state) }
                            }
                        } label: {
                            if let state = board.board.state(card.state) {
                                HStack(spacing: 5) {
                                    Image(systemName: state.symbol).foregroundStyle(state.tint.color)
                                    Text(state.name)
                                }
                            }
                        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }
                    ForEach(board.board.groups) { group in GroupRow(board: board, card: card, group: group) }
                    row("Scadenza") { due(card) }
                    if card.due != nil { row("Ora") { time(card) } }
                    if card.due != nil, let services, services.calendar.rule.isOn { row("Calendario") { calendar(card, services.calendar.rule) } }
                    row("File") { links(card) }
                    if naming {
                        NameField(name: "") { name in
                            board.edit { $0.groups.append(Board.TagGroup(name: name)) }
                            naming = false
                        } cancel: { naming = false }.padding(.leading, 2)
                    } else {
                        Button("Nuovo gruppo di tag", systemImage: "plus") { naming = true }.buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                    }
                }
                Divider()
                TextField("Note", text: text(\.notes), axis: .vertical).textFieldStyle(.plain).lineLimit(4...14)
            }
            .padding(16).frame(width: 320)
            .disabled(!board.isEditable)
            // Il titolo non parte selezionato: un tasto premuto per sbaglio lo cancellerebbe.
            .onAppear { Task { titleFocused = false } }
        } else {
            ContentUnavailableView("Questa attività non esiste più", systemImage: "checklist").frame(width: 320, height: 200)
        }
    }

    private func row(_ title: String, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).foregroundStyle(.secondary).lineLimit(1).frame(width: 78, alignment: .leading)
            value()
            Spacer(minLength: 0)
        }.frame(minHeight: 22)
    }

    private func links(_ card: Board.Card) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(card.links) { link in
                HStack(spacing: 4) {
                    LinkLabel(link: link)
                    Button("Togli \(link.title)", systemImage: "xmark.circle.fill") { edit { $0.links.removeAll { $0.url == link.url } } }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tertiary).help("Togli il collegamento")
                }
            }
            Menu("Aggiungi") {
                Button("Collega un file…") { linking = true }
                Button("Allega l'email scelta in Mail") { MailBridge.attachSelection(board.library) { board.attach($0, to: id) } }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.tertiary).fixedSize()
            .popover(isPresented: $linking, arrowEdge: .bottom) {
                FilePicker(library: board.library, excluding: Set(card.links.compactMap(\.file))) { link in board.attach(link, to: id); linking = false }.themed()
            }
        }
    }

    @ViewBuilder private func due(_ card: Board.Card) -> some View {
        if let day = card.due {
            DatePicker("Scadenza", selection: Binding(get: { day }, set: { new in edit { $0.due = BoardController.noon(new) } }), displayedComponents: .date)
                .labelsHidden().datePickerStyle(.compact).environment(\.locale, Locale(identifier: "it_IT")).fixedSize()
            Button("Togli la scadenza", systemImage: "xmark.circle.fill") { edit { $0.due = nil; $0.time = nil } }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tertiary).help("Togli la scadenza")
        } else {
            Menu("Aggiungi") {
                ForEach([(0, "Oggi"), (1, "Domani"), (7, "Tra una settimana")], id: \.0) { days, name in
                    Button(name) { edit { $0.due = BoardController.noon(Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now) } }
                }
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.tertiary).fixedSize()
        }
    }

    @ViewBuilder private func time(_ card: Board.Card) -> some View {
        if let moment = card.moment, card.time != nil {
            DatePicker("Ora", selection: Binding(get: { moment }, set: { new in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
                edit("ora-\(id)") { $0.time = (parts.hour ?? 0) * 60 + (parts.minute ?? 0) }
            }), displayedComponents: .hourAndMinute).labelsHidden().environment(\.locale, Locale(identifier: "it_IT")).fixedSize()
            Button("Togli l'ora", systemImage: "xmark.circle.fill") { edit { $0.time = nil } }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tertiary).help("Togli l'ora: vale tutto il giorno")
        } else {
            Button("Tutto il giorno") { edit { $0.time = 9 * 60 } }.buttonStyle(.plain).foregroundStyle(.tertiary).help("Aggiungi un'ora")
        }
    }

    /// La scelta a mano vale più della regola delle Impostazioni.
    private func calendar(_ card: Board.Card, _ rule: CalendarRule) -> some View {
        var plain = card
        plain.calendar = nil
        let usual = rule.includes(plain, in: board.noteID)
        return Menu {
            Toggle("Come nelle Impostazioni (\(usual ? "inclusa" : "esclusa"))", isOn: Binding(get: { card.calendar == nil }, set: { _ in edit { $0.calendar = nil } }))
            Divider()
            Toggle("Includi questa attività", isOn: Binding(get: { card.calendar == true }, set: { _ in edit { $0.calendar = true } }))
            Toggle("Escludi questa attività", isOn: Binding(get: { card.calendar == false }, set: { _ in edit { $0.calendar = false } }))
        } label: { Text(rule.includes(card, in: board.noteID) ? "Inclusa" : "Esclusa") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Calendario di Apple")
    }

    private func edit(_ key: String? = nil, _ change: (inout Board.Card) -> Void) { board.edit(key) { $0.update(id, change) } }

    private func text(_ path: WritableKeyPath<Board.Card, String>) -> Binding<String> {
        Binding(get: { board.board.card(id)?[keyPath: path] ?? "" }, set: { new in edit("\(path == \.title ? "nome" : "note")-\(id)") { $0[keyPath: path] = new } })
    }
}

/// Riga di un gruppo di tag: i tag scelti; un clic apre l'elenco per sceglierne o crearne altri.
private struct GroupRow: View {
    let board: BoardController
    let card: Board.Card
    let group: Board.TagGroup
    @State private var picking = false
    @State private var renaming = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if renaming {
                    NameField(name: group.name) { name in board.edit { $0.updateGroup(group.id) { $0.name = name } }; renaming = false } cancel: { renaming = false }
                } else {
                    Text(group.name).foregroundStyle(.secondary).lineLimit(1).help(group.name)
                }
            }.frame(width: 78, alignment: .leading)
            let labels = board.board.labels(card, in: group.id)
            Button { picking = true } label: {
                Group {
                    if labels.isEmpty { Text("Aggiungi").foregroundStyle(.tertiary) } else { FlowLayout(spacing: 5) { ForEach(labels) { TagChip(tag: $0) } } }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("\(group.name): \(labels.isEmpty ? "nessuno" : labels.map(\.name).joined(separator: ", "))")
            .popover(isPresented: $picking, arrowEdge: .bottom) { TagPicker(board: board, id: card.id, group: group.id).themed() }
        }
        .frame(minHeight: 22)
        .contextMenu {
            Button("Rinomina gruppo") { renaming = true }
            Toggle("Più tag insieme", isOn: Binding(get: { group.multiple }, set: { on in board.edit { $0.updateGroup(group.id) { $0.multiple = on } } }))
            Divider()
            Button("Elimina gruppo", role: .destructive) { board.edit { $0.removeGroup(group.id) } }
        }
    }
}

/// Elenco dei tag di un gruppo: si cerca scrivendo, e un nome nuovo si può creare.
struct TagPicker: View {
    let board: BoardController
    let id: UUID
    let group: UUID
    @State private var text = ""
    @State private var renaming: UUID?
    @FocusState private var focused: Bool

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let source = board.board.groups.first { $0.id == group }
        let tags = (source?.tags ?? []).filter { clean.isEmpty || $0.name.localizedStandardContains(clean) }
        let isNew = !clean.isEmpty && source?.tags.contains { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame } == false
        VStack(alignment: .leading, spacing: 2) {
            TextField("Cerca o crea un tag", text: $text).textFieldStyle(.plain).focused($focused).padding(.horizontal, 8).padding(.vertical, 5).onSubmit(submit)
            Divider().padding(.bottom, 3)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tags) { row($0) }
                    if isNew {
                        MenuRow { submit() } label: { HStack(spacing: 5) { Text("Crea"); Text("«\(clean)»").fontWeight(.medium).lineLimit(1) } }
                    }
                    if tags.isEmpty, !isNew { Text("Scrivi un nome per creare il primo tag.").font(.callout).foregroundStyle(.secondary).padding(8) }
                }
            }.scrollBounceBehavior(.basedOnSize).frame(height: min(240, CGFloat(max(1, tags.count + (isNew ? 1 : 0))) * 28 + 4))
        }
        .padding(6).frame(width: 220)
        .onAppear { focused = true }
    }

    private func submit() {
        guard !clean.isEmpty else { return }
        var made: UUID?
        board.edit { b in
            made = b.tag(named: clean, in: group)
            // Scrivere il nome di un tag già scelto non deve toglierlo.
            if let made, b.card(id)?.tags.contains(made) == false { b.toggle(made, on: id) }
        }
        text = ""
        focused = true
    }

    @ViewBuilder private func row(_ tag: Board.Label) -> some View {
        let on = board.board.card(id)?.tags.contains(tag.id) == true
        if renaming == tag.id {
            NameField(name: tag.name) { name in board.edit { $0.updateTag(tag.id) { $0.name = name } }; renaming = nil } cancel: { renaming = nil }
                .padding(.horizontal, 8).frame(height: 28)
        } else {
            MenuRow { board.edit { $0.toggle(tag.id, on: id) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(on ? 1 : 0).accessibilityHidden(true)
                    TagChip(tag: tag)
                    Spacer(minLength: 0)
                }
            } trailing: {
                Menu("Modifica \(tag.name)", systemImage: "ellipsis") { actions(tag) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).labelStyle(.iconOnly).foregroundStyle(.secondary).fixedSize()
            }
            .accessibilityAddTraits(on ? .isSelected : []).contextMenu { actions(tag) }
        }
    }

    @ViewBuilder private func actions(_ tag: Board.Label) -> some View {
        Button("Rinomina") { renaming = tag.id }
        TintMenu(tint: tag.tint) { tint in board.edit { $0.updateTag(tag.id) { $0.tint = tint } } }
        Divider()
        Button("Sposta su") { board.edit { $0.moveTag(tag.id, by: -1) } }
        Button("Sposta giù") { board.edit { $0.moveTag(tag.id, by: 1) } }
        Divider()
        Button("Elimina tag", role: .destructive) { board.edit { $0.removeTag(tag.id) }; board.options.filter.remove(tag.id) }
    }
}

/// Riga che si evidenzia sotto il puntatore, come nel pannello Aa.
struct MenuRow<Label: View, Trailing: View>: View {
    let run: () -> Void
    let label: Label
    let trailing: Trailing
    @State private var hovering = false

    init(run: @escaping () -> Void, @ViewBuilder label: () -> Label, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.run = run; self.label = label(); self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: run) { label.frame(maxWidth: .infinity, alignment: .leading).frame(height: 28).contentShape(.rect) }.buttonStyle(.plain)
            trailing.opacity(hovering ? 1 : 0.001)
        }
        .padding(.horizontal, 7)
        .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 6))
        .onHover { hovering = $0 }
    }
}
