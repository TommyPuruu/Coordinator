import Foundation

/// Linguaggi riconosciuti nei riquadri di codice. Il valore è anche il nome usato in Markdown dopo ```.
enum CodeLanguage: String, CaseIterable, Sendable {
    case swift, python, javascript, typescript, java, kotlin, c, cpp, csharp, go, rust, php, ruby
    case html, css, json, sql, bash, r, matlab, latex

    var label: String {
        switch self {
        case .swift: "Swift"
        case .python: "Python"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .c: "C"
        case .cpp: "C++"
        case .csharp: "C#"
        case .go: "Go"
        case .rust: "Rust"
        case .php: "PHP"
        case .ruby: "Ruby"
        case .html: "HTML"
        case .css: "CSS"
        case .json: "JSON"
        case .sql: "SQL"
        case .bash: "Shell"
        case .r: "R"
        case .matlab: "MATLAB"
        case .latex: "LaTeX"
        }
    }

    /// In ordine alfabetico, per i menu.
    static let sorted = allCases.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }

    /// Dal nome scritto dopo ``` in un testo Markdown.
    init?(fence: String) {
        let name = fence.trimmingCharacters(in: .whitespaces).lowercased().prefix { !$0.isWhitespace && $0 != "{" }
        let aliases: [String: CodeLanguage] = [
            "py": .python, "python3": .python, "js": .javascript, "jsx": .javascript, "node": .javascript, "ts": .typescript, "tsx": .typescript,
            "kt": .kotlin, "h": .c, "c++": .cpp, "cc": .cpp, "hpp": .cpp, "cs": .csharp, "c#": .csharp, "golang": .go, "rs": .rust, "rb": .ruby,
            "xml": .html, "svg": .html, "scss": .css, "sh": .bash, "zsh": .bash, "shell": .bash, "tex": .latex,
        ]
        guard let found = CodeLanguage(rawValue: String(name)) ?? aliases[String(name)] else { return nil }
        self = found
    }
}
