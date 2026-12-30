import SwiftUI

/// Colore del tema: icone, selezioni, link, tag e spunte.
enum Theme: String, CaseIterable, Sendable {
    case cyan, blue, purple, pink, red, orange, yellow, green, graphite

    static let key = "theme"
    static var current: Theme { UserDefaults.standard.string(forKey: key).flatMap(Theme.init) ?? .cyan }

    var label: String {
        switch self {
        case .cyan: "Ciano"
        case .blue: "Blu"
        case .purple: "Viola"
        case .pink: "Rosa"
        case .red: "Rosso"
        case .orange: "Arancione"
        case .yellow: "Giallo"
        case .green: "Verde"
        case .graphite: "Grafite"
        }
    }

    /// Valori sRGB per il tema chiaro e per quello scuro. Tranne il ciano, sono quelli delle Impostazioni di macOS.
    private var values: (light: Int, dark: Int) {
        switch self {
        case .cyan: (0x007278, 0x00BABB)
        case .blue: (0x007AFF, 0x007AFF)
        case .purple: (0x953D96, 0xA550A7)
        case .pink: (0xF74F9E, 0xF74F9E)
        case .red: (0xE0383E, 0xFF5257)
        case .orange: (0xF7821B, 0xF7821B)
        case .yellow: (0xFFC726, 0xFFC600)
        case .green: (0x62BA46, 0x62BA46)
        case .graphite: (0x989898, 0x8C8C8C)
        }
    }

    /// Fondo della riga selezionata, misurato su `selectedContentBackgroundColor` con ciascun accento di macOS.
    /// Il ciano non esiste in macOS: segue la stessa proporzione.
    private var selectionValues: (light: Int, dark: Int) {
        switch self {
        case .cyan: (0x00646A, 0x009192)
        case .blue: (0x0064E1, 0x0059D1)
        case .purple: (0x7D2A7E, 0x803482)
        case .pink: (0xD93B86, 0xC93379)
        case .red: (0xC4262B, 0xD13539)
        case .orange: (0xD96B0A, 0xC96003)
        case .yellow: (0xE1AC15, 0xD19E00)
        case .green: (0x4DA033, 0x43932A)
        case .graphite: (0x808080, 0x696969)
        }
    }

    var nsColor: NSColor { Self.dynamic(values) }
    var selection: NSColor { Self.dynamic(selectionValues) }
    /// Fondo del testo selezionato: come macOS, 30% di accento sul bianco oppure su un grigio medio.
    var textSelection: NSColor {
        Self.dynamic(values, light: { $0.blended(withFraction: 0.7, of: .white) ?? $0 },
                     dark: { $0.blended(withFraction: 0.7, of: NSColor(srgbRed: 0.353, green: 0.353, blue: 0.353, alpha: 1)) ?? $0 })
    }
    var color: Color { Color(nsColor: nsColor) }

    /// Per link e tag. Le tinte luminose vengono scurite sul bianco, quelle cupe schiarite sul nero.
    var textColor: NSColor {
        let bright = [.orange, .yellow, .green, .graphite].contains(self)
        let dull = [.purple, .graphite].contains(self)
        let darker = self == .yellow ? 0.5 : bright ? 0.4 : self == .pink ? 0.2 : 0
        return Self.dynamic(values, light: { $0.blended(withFraction: darker, of: .black) ?? $0 },
                            dark: { dull ? $0.blended(withFraction: 0.3, of: .white) ?? $0 : $0 })
    }

    /// Per spunte e scritte sopra il colore pieno.
    var onColor: NSColor { self == .yellow ? NSColor(white: 0.12, alpha: 1) : .white }

    private static func dynamic(_ values: (light: Int, dark: Int), light: (NSColor) -> NSColor = { $0 }, dark: (NSColor) -> NSColor = { $0 }) -> NSColor {
        func rgb(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        let pair = (light(rgb(values.light)), dark(rgb(values.dark)))
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? pair.0 : pair.1 }
    }
}

extension Theme {
    /// Anello di messa a fuoco e voci evidenziate nei menu usano solo l'accento di sistema, che AppKit legge all'avvio.
    /// La chiave non è documentata: se macOS la ignorasse, quei dettagli resterebbero del colore predefinito.
    static func registerSystemAccent() {
        let codes: [Theme: Int] = [.graphite: -1, .red: 0, .orange: 1, .yellow: 2, .green: 3, .blue: 4, .purple: 5, .pink: 6]
        if let code = codes[current] { UserDefaults.standard.register(defaults: ["AppleAccentColor": code]) }
    }
}

extension Note { var iconTheme: Theme? { iconColor.flatMap(Theme.init) } }

private struct Themed: ViewModifier {
    @AppStorage(Theme.key) private var theme: Theme = .cyan
    func body(content: Content) -> some View { content.tint(theme.color).environment(\.theme, theme) }
}

extension EnvironmentValues { @Entry var theme: Theme = .cyan }
extension View {
    /// Applica il colore scelto nelle Impostazioni. Va messo alla radice di ogni finestra.
    func themed() -> some View { modifier(Themed()) }
}
