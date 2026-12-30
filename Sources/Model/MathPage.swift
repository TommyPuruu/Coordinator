import Foundation

/// Contenuto di una pagina matematica: blocchi di Typst e grafici, uno sotto l'altro.
/// La numerazione, le definizioni (`#let`) e le regole (`#set`) valgono per tutti i blocchi che seguono, come in un unico file.
struct MathPage: Codable, Equatable, Sendable {
    struct Block: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text = ""
        var graph: GraphDocument?

        init(_ text: String = "", graph: GraphDocument? = nil) { self.text = text; self.graph = graph }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            graph = try c.decodeIfPresent(GraphDocument.self, forKey: .graph)
        }

        var isBlank: Bool { graph == nil && text.allSatisfy(\.isWhitespace) }
        /// Il blocco come si scrive in un file Typst. Un grafico è un riquadro di codice con le sue funzioni.
        var source: String { graph.map { "```grafico\n\($0.text)\n```" } ?? text }
    }

    var blocks: [Block] = []

    init(blocks: [Block] = []) { self.blocks = blocks }
    init(source: String) {
        blocks = Self.split(source.trimmingCharacters(in: .newlines), joinLists: true).map(\.text).filter { !$0.allSatisfy(\.isWhitespace) }.map { text in
            guard text.hasPrefix("```grafico\n"), text.hasSuffix("```") else { return Block(text) }
            return Block(graph: GraphDocument(text: String(text.dropFirst(11).dropLast(3)), data: nil))
        }
    }

    var isBlank: Bool { blocks.allSatisfy(\.isBlank) }
    var source: String { blocks.filter { !$0.isBlank }.map(\.source).joined(separator: "\n\n") }
    func index(_ id: UUID?) -> Int? { blocks.firstIndex { $0.id == id } }

    /// Prima riga di testo, per l'elenco delle note.
    var summary: String {
        for block in blocks where block.graph == nil {
            guard let line = block.text.split(separator: "\n").first?.trimmingCharacters(in: .whitespaces), let first = line.first, !"$#`/".contains(first) else { continue }
            let clean = line.drop { "=-+ ".contains($0) }.filter { !"*_$".contains($0) }
            if !clean.isEmpty { return String(clean.prefix(200)) }
        }
        let graphs = blocks.count { $0.graph != nil }, formulas = blocks.count { $0.graph == nil && $0.text.contains("$") }
        return [(formulas, "formula", "formule"), (graphs, "grafico", "grafici")].filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }.joined(separator: ", ")
    }

    // MARK: Divisione in blocchi

    /// Una riga vuota separa due blocchi, tranne dentro formule, codice e parentesi di una funzione.
    /// `range` è la posizione del blocco nel testo, in caratteri UTF-16.
    static func split(_ text: String, joinLists: Bool = false) -> [(text: String, range: NSRange)] {
        let s = text as NSString, c = Array(text.utf16), n = c.count
        func at(_ i: Int, _ word: String) -> Bool { let w = Array(word.utf16); return i + w.count <= n && Array(c[i..<(i + w.count)]) == w }
        func isLetter(_ i: Int) -> Bool { i < n && (c[i] >= 65 && c[i] <= 90 || c[i] >= 97 && c[i] <= 122 || c[i] == 95) }

        var out: [(String, NSRange)] = [], start = 0, i = 0
        func close(_ end: Int) { let r = NSRange(location: start, length: end - start); out.append((s.substring(with: r), r)) }
        while i < n {
            switch c[i] {
            case 92: i += 2 // Barra inversa: il segno dopo è testo.
            case 96 where at(i, "```"): i = end(ofRaw: i, c) ?? n
            case 36: i = end(ofMath: i, c) ?? i + 1
            case 35 where isLetter(i + 1): i = end(ofCode: i, c) ?? i + 1
            case 10:
                // Tutte le righe vuote insieme.
                var j = i + 1, last = i, found = false
                while j < n { if c[j] == 10 { found = true; last = j } else if c[j] != 32, c[j] != 9 { break }; j += 1 }
                if found { close(i); start = last + 1; i = last + 1 } else { i += 1 }
            default: i += 1
            }
        }
        close(n)
        guard joinLists else { return out }
        // Le voci di un elenco restano insieme anche se tra loro c'è una riga vuota: altrimenti la numerazione ricomincerebbe.
        func marker(_ t: String) -> Character? { t.count > 1 && t[t.index(after: t.startIndex)] == " " && "-+/".contains(t.first!) ? t.first : nil }
        return out.reduce(into: []) { all, piece in
            if let last = all.last, let kind = marker(last.0), marker(piece.0) == kind || piece.0.hasPrefix("  ") {
                let r = NSRange(location: last.1.location, length: NSMaxRange(piece.1) - last.1.location)
                all[all.count - 1] = (s.substring(with: r), r)
            } else { all.append(piece) }
        }
    }

    private static func end(ofRaw i: Int, _ c: [UInt16]) -> Int? {
        var j = i + 3
        while j + 2 < c.count { if c[j] == 96, c[j + 1] == 96, c[j + 2] == 96 { return j + 3 }; j += 1 }
        return nil
    }

    /// Una formula mai chiusa non vale: così l'errore resta nel suo blocco.
    private static func end(ofMath i: Int, _ c: [UInt16]) -> Int? {
        var j = i + 1
        while j < c.count { if c[j] == 92 { j += 2; continue }; if c[j] == 36 { return j + 1 }; j += 1 }
        return nil
    }

    /// `#funzione(…)[…]`, `#let f = { … }`: fino alla fine della riga in cui tutte le parentesi sono chiuse.
    private static func end(ofCode i: Int, _ c: [UInt16]) -> Int? {
        var j = i + 1, open: [UInt16] = [], any = false
        while j < c.count {
            switch c[j] {
            case 40, 91, 123: open.append(c[j]); any = true
            case 41, 93, 125: if open.popLast() == nil { return j }
            case 34 where open.last == 40 || open.last == 123:
                j += 1
                while j < c.count, c[j] != 34 { j += c[j] == 92 ? 2 : 1 }
            case 36 where !open.isEmpty: j = (end(ofMath: j, c) ?? j + 1) - 1
            case 10 where open.isEmpty: return j
            default: break
            }
            j += 1
        }
        return open.isEmpty && any ? min(j, c.count) : nil
    }
}
