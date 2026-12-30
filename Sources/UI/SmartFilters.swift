import SwiftUI

/// Costruttore dei filtri di una cartella smart.
struct SmartFilters: View {
    @Binding var rule: SmartRule
    let tags: [String]
    let folders: [Folder]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Includi le note che soddisfano")
                Picker("Condizione", selection: $rule.any) {
                    Text("tutti").tag(false)
                    Text("almeno uno").tag(true)
                }.labelsHidden().tint(nil).fixedSize()
                Text(rule.any ? "dei seguenti filtri:" : "i seguenti filtri:")
            }.padding(.bottom, 14)
            Divider()
            ForEach(rule.filters.indices, id: \.self) { i in
                row(i).padding(.vertical, 8)
                Divider()
            }
        }
    }

    /// Una riga appena tolta può essere ancora letta durante l'aggiornamento.
    private func filter(_ i: Int) -> Binding<SmartFilter> {
        Binding(get: { rule.filters.indices.contains(i) ? rule.filters[i] : SmartFilter() },
                set: { if rule.filters.indices.contains(i) { rule.filters[i] = $0 } })
    }

    private func row(_ i: Int) -> some View {
        let item = filter(i)
        return HStack(alignment: .top, spacing: 8) {
            Picker("Filtro", selection: Binding(get: { item.wrappedValue.kind }, set: { item.wrappedValue = SmartFilter($0) })) {
                ForEach(SmartFilter.Kind.allCases, id: \.self) { Text($0.label) }
            }.labelsHidden().tint(nil).frame(width: 145)
            Picker("Condizione", selection: item.option) {
                ForEach(item.wrappedValue.kind.options, id: \.self) { Text($0.label) }
            }.labelsHidden().tint(nil).frame(width: 180)
            if item.wrappedValue.needsTags { TagField(filter: item, all: tags) }
            else if item.wrappedValue.kind == .folders {
                Picker("Cartella", selection: item.folder) {
                    Text("Scegli…").tag(UUID?.none)
                    ForEach(folders) { Text($0.name).tag(UUID?.some($0.id)) }
                }.labelsHidden().tint(nil)
            }
            Spacer(minLength: 0)
            round("Togli filtro", "minus") { if rule.filters.indices.contains(i) { rule.filters.remove(at: i) } }.disabled(rule.filters.count == 1)
            round("Aggiungi filtro", "plus") { rule.filters.insert(SmartFilter(), at: i + 1) }
        }
    }

    private func round(_ name: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 20, height: 20)
                .background(.quaternary, in: .circle).contentShape(.circle)
        }.buttonStyle(.plain).padding(.top, 2).help(name).accessibilityLabel(name)
    }
}

/// Campo in cui i tag scritti diventano etichette. Spazio, virgola o Invio confermano, Cancella toglie l'ultima.
private struct TagField: View {
    @Binding var filter: SmartFilter
    let all: [String]
    @FocusState private var focused: Bool

    private var suggestions: [String] {
        let typed = SmartFilter.parse(filter.draft).first ?? ""
        return all.filter { !filter.tags.contains($0) && !typed.isEmpty && $0.hasPrefix(typed) && $0 != typed }
    }

    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(filter.tags, id: \.self) { token($0) }
            TextField("Tag", text: $filter.draft, prompt: Text(filter.tags.isEmpty ? "Scrivi un tag" : ""))
                .labelsHidden().textFieldStyle(.plain).focused($focused)
                .frame(width: filter.tags.isEmpty ? 100 : max(28, CGFloat(filter.draft.count) * 8 + 16), height: 18)
                .textInputSuggestions { ForEach(suggestions, id: \.self) { Text("#" + $0).textInputCompletion($0 + " ") } }
                .onChange(of: filter.draft) { if filter.draft.contains(where: { " ,".contains($0) }) { filter.commitDraft() } }
                .onKeyPress(.return) { commit() }
                .onKeyPress(.delete) {
                    guard filter.draft.isEmpty, !filter.tags.isEmpty else { return .ignored }
                    filter.tags.removeLast()
                    return .handled
                }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.background, in: .rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: focused ? 2 : 1) }
        .contentShape(.rect).onTapGesture { focused = true }
        .onAppear { focused = true }
    }

    private func commit() -> KeyPress.Result {
        guard !filter.draft.isEmpty else { return .ignored }
        filter.commitDraft()
        return .handled
    }

    private func token(_ tag: String) -> some View {
        Menu {
            ForEach(all.filter { !filter.tags.contains($0) }, id: \.self) { other in
                Button("#" + other) { if let i = filter.tags.firstIndex(of: tag) { filter.tags[i] = other } }
            }
            Divider()
            Button("Togli #\(tag)") { filter.tags.removeAll { $0 == tag } }
        } label: {
            HStack(spacing: 3) {
                Text("#" + tag)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).accessibilityHidden(true)
            }
            .padding(.horizontal, 5).frame(height: 18)
            .background(.tint.opacity(0.3), in: .rect(cornerRadius: 3)).contentShape(.rect)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
