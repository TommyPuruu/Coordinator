import SwiftUI

/// Impostazioni dell'app, dal menu Coordinator (⌘,).
struct SettingsView: View {
    @AppStorage(Theme.key) private var theme: Theme = .cyan

    var body: some View {
        Form {
            Section("Tema") {
                LabeledContent("Colore") {
                    HStack(alignment: .top, spacing: 12) { ForEach(Theme.allCases, id: \.self, content: dot) }
                        // Il nome sta sotto il pallino scelto senza allargarne la colonna.
                        .padding(.bottom, 18)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize()
    }

    private func dot(_ option: Theme) -> some View {
        Button { theme = option } label: {
            Circle().fill(option.color).frame(width: 22, height: 22)
                .overlay { if option == theme { Circle().strokeBorder(option.color, lineWidth: 2.5).padding(-5) } }
                .overlay(alignment: .top) {
                    if option == theme { Text(option.label).font(.caption).foregroundStyle(.secondary).fixedSize().offset(y: 29) }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(option.label)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(option == theme ? .isSelected : [])
    }
}
