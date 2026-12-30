import Foundation

/// Il contenuto di una nota: un elenco di paragrafi, indipendente da come viene disegnato.
struct NoteDocument: Codable, Equatable, Sendable {
    var paragraphs: [Paragraph]
    /// Presente solo nelle bacheche. In quel caso i paragrafi sono il titolo e la descrizione.
    var board: Board?
    /// Presente solo nelle pagine matematiche, con la stessa regola.
    var math: MathPage?

    init(paragraphs: [Paragraph] = [Paragraph(block: Block(kind: .title))], board: Board? = nil, math: MathPage? = nil) {
        self.paragraphs = paragraphs
        self.board = board
        self.math = math
    }

    var kind: FileKind { board != nil ? .board : math != nil ? .math : .note }

    var plainText: String { (paragraphs.map(\.text) + (board.map { [$0.plainText] } ?? []) + (math.map { [$0.source] } ?? [])).joined(separator: "\n") }
    /// Solo testo, con le attività della bacheca o il Typst della pagina matematica sotto la descrizione.
    var flattened: NoteDocument { NoteDocument(paragraphs: paragraphs + (board?.paragraphs ?? []) + (math?.source.components(separatedBy: "\n").map { Paragraph(.body, $0) } ?? [])) }
    var isBlank: Bool {
        (board?.isUntouched ?? true) && (math?.isBlank ?? true) && paragraphs.allSatisfy { p in p.block.cell == nil && p.runs.allSatisfy { $0.file == nil && $0.text.allSatisfy(\.isWhitespace) } }
    }
    var files: [String] { paragraphs.flatMap { $0.runs.compactMap(\.file) } }
    var hasChecklist: Bool { paragraphs.contains { $0.block.kind == .check } }

    /// Le parole precedute da # diventano tag. Il testo monospaziato è escluso.
    var tags: Set<String> {
        var found = Set<String>()
        for p in paragraphs where p.block.kind != .mono {
            for range in Self.tagRanges(in: p.text) {
                found.insert((p.text as NSString).substring(with: range).dropFirst().lowercased())
            }
        }
        for text in board?.cards.flatMap({ [$0.title, $0.notes] }) ?? [] {
            for range in Self.tagRanges(in: text) { found.insert((text as NSString).substring(with: range).dropFirst().lowercased()) }
        }
        return found
    }

    private static let tagPattern = try! NSRegularExpression(pattern: "(?<![\\w#/&])#[\\p{L}_][\\p{L}\\p{N}_-]*")

    static func tagRanges(in text: String) -> [NSRange] {
        guard text.utf8.contains(UInt8(ascii: "#")) else { return [] }
        return tagPattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    /// Paragrafi da mostrare, ciascuno con quelli nascosti nella sua sezione chiusa.
    var visible: [(paragraph: Paragraph, hidden: [Paragraph])] {
        var out: [(Paragraph, [Paragraph])] = [], i = 0
        while i < paragraphs.count {
            var p = paragraphs[i]
            let end = p.block.collapsed ? sectionEnd(i) : i + 1
            p.block.collapsed = end > i + 1
            out.append((p, Array(paragraphs[(i + 1)..<end])))
            i = end
        }
        return out
    }

    /// Primo paragrafo dopo la sezione che comincia in `i`.
    func sectionEnd(_ i: Int) -> Int {
        guard let level = paragraphs[i].block.kind.level, paragraphs[i].block.cell == nil else { return i + 1 }
        var end = i + 1
        while end < paragraphs.count {
            if paragraphs[end].block.cell == nil, let other = paragraphs[end].block.kind.level, other <= level { break }
            end += 1
        }
        return end
    }

    /// Un paragrafo normale separa sempre una tabella dalla successiva e dalla fine della nota.
    mutating func separateTables() {
        var out: [Paragraph] = []
        for p in paragraphs {
            if let last = out.last?.block.cell, let cell = p.block.cell, last.table != cell.table { out.append(Paragraph(block: Block())) }
            out.append(p)
        }
        if out.last?.block.cell != nil { out.append(Paragraph(block: Block())) }
        paragraphs = out
    }

    var titleAndSnippet: (String, String) {
        if let summary = board?.summary ?? math?.summary { return (String((paragraphs.first?.text ?? "").trimmingCharacters(in: .whitespaces).prefix(200)), summary) }
        let lines = paragraphs.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (String((lines.first ?? "").prefix(200)), String((lines.dropFirst().first ?? "").prefix(200)))
    }
}

struct Paragraph: Codable, Equatable, Sendable {
    var block = Block()
    var runs: [Run] = []
    var text: String { runs.map { $0.file == nil ? $0.text : "" }.joined() }

    init(block: Block = Block(), runs: [Run] = []) { self.block = block; self.runs = runs }
    init(_ kind: Block.Kind, _ text: String) {
        block = Block(kind: kind)
        runs = text.isEmpty ? [] : [Run(text: text)]
    }
}

/// Formato dell'intero paragrafo.
struct Block: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case title, heading, subheading, body, mono, bullet, dash, number, check, divider
        var isList: Bool { [.bullet, .dash, .number, .check].contains(self) }
        var isHeading: Bool { level != nil }
        /// Livello del titolo: una sezione finisce al primo titolo di livello uguale o superiore.
        var level: Int? { switch self { case .title: 0; case .heading: 1; case .subheading: 2; default: nil } }
    }
    enum Align: String, Codable, CaseIterable, Sendable { case natural, center, right, justified }
    struct Cell: Codable, Hashable, Sendable {
        var table: UUID
        var row: Int
        var column: Int
        var columns: Int
    }

    var kind: Kind = .body
    var checked = false
    var indent = 0
    var align: Align = .natural
    var quote = false
    var cell: Cell?
    /// Titolo con la sezione chiusa.
    var collapsed = false
    /// Linguaggio del riquadro di codice. Resta testo libero: un nome sconosciuto non deve impedire di leggere la nota.
    var language: String?
    var codeLanguage: CodeLanguage? { kind == .mono ? language.flatMap { CodeLanguage(rawValue: $0) } : nil }

    init(kind: Kind = .body, indent: Int = 0, cell: Cell? = nil) {
        self.kind = kind; self.indent = indent; self.cell = cell
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .body
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        indent = try c.decodeIfPresent(Int.self, forKey: .indent) ?? 0
        align = try c.decodeIfPresent(Align.self, forKey: .align) ?? .natural
        quote = try c.decodeIfPresent(Bool.self, forKey: .quote) ?? false
        cell = try c.decodeIfPresent(Cell.self, forKey: .cell)
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        language = try c.decodeIfPresent(String.self, forKey: .language)
    }
}

enum Highlight: String, Codable, CaseIterable, Sendable {
    case purple, pink, orange, mint, blue
    var label: String {
        switch self {
        case .purple: "Viola"
        case .pink: "Rosa"
        case .orange: "Arancione"
        case .mint: "Menta"
        case .blue: "Blu"
        }
    }

    /// Le note scritte con la prima tavolozza passano alla tinta più vicina.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        let old: [String: Highlight] = ["amber": .orange, "coral": .pink, "sky": .blue, "lilac": .purple]
        self = Highlight(rawValue: raw) ?? old[raw] ?? .orange
    }
}

/// Formato dei caratteri.
struct Inline: Codable, Hashable, Sendable {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var highlight: Highlight?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strike = try c.decodeIfPresent(Bool.self, forKey: .strike) ?? false
        highlight = try c.decodeIfPresent(Highlight.self, forKey: .highlight)
    }
}

struct Run: Codable, Equatable, Sendable {
    var text: String
    var style = Inline()
    var link: String?
    /// Nome del file allegato: in questo caso `text` è vuoto.
    var file: String?

    init(text: String, style: Inline = Inline(), link: String? = nil, file: String? = nil) {
        self.text = text; self.style = style; self.link = link; self.file = file
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        style = try c.decodeIfPresent(Inline.self, forKey: .style) ?? Inline()
        link = try c.decodeIfPresent(String.self, forKey: .link)
        file = try c.decodeIfPresent(String.self, forKey: .file)
    }
}
