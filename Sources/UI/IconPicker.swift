import SwiftUI

/// Griglia delle icone con i colori, aperta con un clic accanto al titolo. Resta aperta per scegliere entrambi.
struct IconPicker: View {
    @Binding var icon: NoteIcon?
    @Binding var color: Theme?
    /// Per gli stati delle bacheche: i colori sono quelli dei tag, senza "Come il tema".
    var tint: Binding<Board.Tint>?
    var removeTitle = "Rimuovi icona"
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header("Colore")
            HStack(spacing: 0) {
                if let tint {
                    ForEach(Board.Tint.allCases, id: \.self) { option in
                        dot(option.label, option.color, on: tint.wrappedValue == option) { tint.wrappedValue = option }
                    }
                } else {
                    dot("Come il tema", theme.color, dashed: true, on: color == nil) { color = nil }
                    ForEach(Theme.allCases, id: \.self) { option in dot(option.label, option.color, on: color == option) { color = option } }
                }
            }
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(NoteIcon.Group.allCases, id: \.self) { group in
                            header(group.rawValue).padding(.top, 4)
                            HStack(spacing: 0) { ForEach(group.icons, id: \.self, content: button) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 190)
                // Si apre sull'icona già scelta.
                .onAppear { if let icon { scroll.scrollTo(icon, anchor: .center) } }
            }
            Divider()
            Button(removeTitle) { icon = nil }.tint(nil)
                .disabled(icon == nil).controlSize(.small).frame(maxWidth: .infinity).padding(.top, 2)
        }.padding(10).frame(width: 270)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary).padding(.leading, 5).accessibilityAddTraits(.isHeader)
    }

    /// Il primo pallino, tratteggiato, segue il colore del tema.
    private func dot(_ name: String, _ shown: Color, dashed: Bool = false, on: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Group {
                if dashed { Circle().strokeBorder(shown, style: StrokeStyle(lineWidth: 2, dash: [3, 2.4])) } else { Circle().fill(shown) }
            }
            .frame(width: 15, height: 15)
            .overlay { if on { Circle().strokeBorder(shown, lineWidth: 2).padding(-3.5) } }
            .frame(width: 25, height: 25).contentShape(.rect)
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func button(_ option: NoteIcon) -> some View {
        let on = option == icon, fill = tint?.wrappedValue.color ?? (color ?? theme).color, mark = tint?.wrappedValue.onColor ?? (color ?? theme).onColor
        return Button { icon = option } label: {
            Image(systemName: option.symbol).font(.system(size: 15)).frame(width: 30, height: 27)
                .foregroundStyle(on ? Color(nsColor: mark) : .primary)
                .background(on ? fill : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(option.label).accessibilityLabel(option.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension IconPicker {
    init(note id: UUID, in library: Library) {
        self.init(icon: Binding(get: { library.note(id)?.noteIcon }, set: { library.setIcon($0, for: [id]) }),
                  color: Binding(get: { library.note(id)?.iconTheme }, set: { library.setIconColor($0, for: [id]) }))
    }
}

/// Le stesse icone come sottomenu, per il menu File e il menu contestuale.
struct IconMenu: View {
    let library: Library
    let ids: Set<UUID>

    var body: some View {
        let notes = library.notes.filter { ids.contains($0.id) }
        let icons = Set(notes.map(\.noteIcon)), colors = Set(notes.map(\.iconTheme))
        Menu("Icona", systemImage: "star") {
            Toggle("Nessuna", isOn: Binding(get: { icons == [nil] }, set: { _ in library.setIcon(nil, for: ids) }))
            Menu("Colore") {
                Toggle("Come il tema", isOn: Binding(get: { colors == [nil] }, set: { _ in library.setIconColor(nil, for: ids) }))
                Divider()
                ForEach(Theme.allCases, id: \.self) { color in
                    Toggle(isOn: Binding(get: { colors == [color] }, set: { _ in library.setIconColor(color, for: ids) })) { MenuLabel(title: color.label, image: .dot(color.nsColor)) }
                }
            }
            Divider()
            ForEach(NoteIcon.Group.allCases, id: \.self) { group in
                Menu(group.rawValue) {
                    ForEach(group.icons, id: \.self) { icon in
                        Toggle(icon.label, systemImage: icon.symbol, isOn: Binding(get: { icons == [icon] }, set: { _ in library.setIcon(icon, for: ids) }))
                    }.labelStyle(.titleAndIcon)
                }
            }
        }
    }
}
