import Foundation

enum Markdown {
    static func export(_ document: NoteDocument) -> String {
        var lines: [String] = [], number = 0, inCode = false, previousTable: Block.Cell?
        var row: [String] = []
        func flushRow(_ cell: Block.Cell) {
            lines.append("| " + row.joined(separator: " | ") + " |")
            if cell.row == 0 { lines.append("|" + String(repeating: " --- |", count: cell.columns)) }
            row = []
        }
        for p in document.flattened.paragraphs {
            if let cell = p.block.cell {
                if let last = previousTable, last.row != cell.row || last.table != cell.table { flushRow(last) }
                if let last = previousTable, last == cell, !row.isEmpty { row[row.count - 1] += "<br>" + inline(p.runs) }
                else { row.append(inline(p.runs).replacingOccurrences(of: "|", with: "\\|")) }
                previousTable = cell
                continue
            }
            if let last = previousTable { flushRow(last); previousTable = nil }
            if (p.block.kind == .mono) != inCode { lines.append("```" + (p.block.codeLanguage?.rawValue ?? "")); inCode.toggle() }
            number = p.block.kind == .number ? number + 1 : 0
            let pad = String(repeating: "    ", count: p.block.indent)
            let text = p.block.kind == .mono ? p.text : inline(p.runs)
            let body: String = switch p.block.kind {
            case .title: "# " + text
            case .heading: "## " + text
            case .subheading: "### " + text
            case .bullet, .dash: pad + "- " + text
            case .number: pad + "\(number). " + text
            case .check: pad + (p.block.checked ? "- [x] " : "- [ ] ") + text
            case .divider: "---"
            case .body, .mono: text
            }
            lines.append(p.text.isEmpty && p.block.kind.isHeading ? "" : (p.block.quote ? "> " : "") + body)
        }
        if let last = previousTable { flushRow(last) }
        if inCode { lines.append("```") }
        return lines.joined(separator: "\n")
    }

    private static func inline(_ runs: [Run]) -> String {
        runs.map { run in
            if let file = run.file { return "![\(file)](\(file))" }
            guard !run.text.allSatisfy(\.isWhitespace) else { return run.text }
            var s = run.text
            if run.style.bold { s = "**\(s)**" }
            if run.style.italic { s = "*\(s)*" }
            if run.style.strike { s = "~~\(s)~~" }
            if let link = run.link, link != run.text { s = "[\(s)](\(link))" }
            return s
        }.joined()
    }

    static func parse(_ source: String) -> NoteDocument {
        var out: [Paragraph] = [], inCode = false, language: CodeLanguage?
        for raw in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if raw.hasPrefix("```") {
                inCode.toggle()
                language = inCode ? CodeLanguage(fence: String(raw.dropFirst(3))) : nil
                continue
            }
            if inCode {
                var p = Paragraph(.mono, raw)
                p.block.language = language?.rawValue
                out.append(p)
                continue
            }
            let spaces = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            var line = raw.trimmingCharacters(in: .whitespaces)
            var block = Block()
            if line == "---" { out.append(Paragraph(block: Block(kind: .divider))); continue }
            if line.hasPrefix("> ") { block.quote = true; line = String(line.dropFirst(2)) }
            let prefixes: [(String, Block.Kind, Bool)] = [
                ("### ", .subheading, false), ("## ", .heading, false), ("# ", .title, false),
                ("- [x] ", .check, true), ("- [X] ", .check, true), ("- [ ] ", .check, false),
                ("- ", .dash, false), ("* ", .bullet, false),
            ]
            if let (prefix, kind, checked) = prefixes.first(where: { line.hasPrefix($0.0) }) {
                block.kind = kind
                block.checked = checked
                line = String(line.dropFirst(prefix.count))
            } else if let match = line.range(of: "^\\d+[.)] ", options: .regularExpression) {
                block.kind = .number
                line.removeSubrange(match)
            }
            if block.kind.isList { block.indent = min(spaces / 2, 8) }
            out.append(Paragraph(block: block, runs: runs(line)))
        }
        return NoteDocument(paragraphs: out.isEmpty ? [Paragraph(.title, "")] : out)
    }

    private static func runs(_ line: String) -> [Run] {
        guard !line.isEmpty else { return [] }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: line, options: options) else { return [Run(text: line)] }
        return parsed.runs.map { piece in
            var style = Inline()
            if let intent = piece.inlinePresentationIntent {
                style.bold = intent.contains(.stronglyEmphasized)
                style.italic = intent.contains(.emphasized)
                style.strike = intent.contains(.strikethrough)
            }
            return Run(text: String(parsed[piece.range].characters), style: style, link: piece.link?.absoluteString)
        }
    }
}
