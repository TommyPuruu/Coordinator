import Foundation

/// Compone il testo Typst da dare al compilatore, per lo schermo e per l'esportazione.
enum TypstSource {
    /// Un pezzo da disegnare per conto suo.
    struct Slot: Sendable { var key: String; var text: String }
    struct Look: Equatable, Sendable { var width = 600.0; var size = 13.0; var text = "#000000"; var accent = "#0088ff" }

    /// Spazio in più sopra e sotto ogni pezzo: una formula alta in fondo a un paragrafo sporge dalla riga e non va tagliata.
    static let bleed = 6.0

    /// Nomi italiani delle funzioni e riquadri per gli appunti. Fanno parte anche del file Typst esportato.
    static let helpers = """
    #let sen = math.op("sen"); #let tg = math.op("tg"); #let cotg = math.op("cotg"); #let arcsen = math.op("arcsen"); #let arctg = math.op("arctg")
    #let senh = math.op("senh"); #let tgh = math.op("tgh"); #let sgn = math.op("sgn"); #let MCD = math.op("MCD"); #let mcm = math.op("mcm")
    #let grad = math.op("grad"); #let rot = math.op("rot"); #let rg = math.op("rg")
    #let riquadro(nome, argomenti, fine: none) = { let a = argomenti.pos(); block(width: 100%, inset: (left: 12pt, y: 3pt), stroke: (left: 2pt + gray))[#strong(nome)#if a.len() > 1 [ (#a.first())]*.* #a.at(-1, default: [])#fine] }
    #let definizione(..a) = riquadro("Definizione", a)
    #let teorema(..a) = riquadro("Teorema", a)
    #let dimostrazione(..a) = riquadro("Dimostrazione", a, fine: [#h(1fr)#sym.square])
    #let esempio(..a) = riquadro("Esempio", a)
    """

    private static func style(_ look: Look) -> String {
        """
        #set text(font: ("SF NS", "New Computer Modern"), size: \(look.size)pt, fill: rgb("\(look.text)"), lang: "it")
        #set par(leading: 0.7em)
        #show raw: set text(font: ("SF NS Mono", "DejaVu Sans Mono"))
        #show raw.where(block: true): it => block(width: 100%, inset: 10pt, radius: 6pt, fill: rgb("\(look.text)").transparentize(93%), it)
        #show math.equation: set text(font: "New Computer Modern Math", size: 1.12em)
        #show link: set text(fill: rgb("\(look.accent)"))
        #set table(stroke: 0.5pt + rgb("\(look.text)").transparentize(65%), inset: 7pt)
        #set line(stroke: 0.5pt + rgb("\(look.text)"))
        #let risultato = rgb("\(look.accent)")
        \(helpers)
        """
    }

    /// Ogni pezzo su una pagina alta quanto serve, dentro un solo documento. `lines` è la prima riga di ogni pezzo.
    static func pages(_ slots: [Slot], _ look: Look, without broken: Set<String> = []) -> (source: String, lines: [Int]) {
        var out = "#set page(width: \(look.width)pt, height: auto, margin: (x: 0pt, y: \(4 + bleed)pt), fill: none)\n" + style(look) + "\n"
        var line = out.count { $0 == "\n" } + 1, lines: [Int] = []
        for (i, slot) in slots.enumerated() {
            if i > 0 { out += "#pagebreak(weak: false)\n"; line += 1 }
            lines.append(line)
            let text = (broken.contains(slot.key) ? "" : displayable(slot.text)) + "\n"
            out += text
            line += text.count { $0 == "\n" }
        }
        return (out, lines)
    }

    /// Vero se il pezzo non cambia gli altri e non dipende da loro: niente definizioni, regole, contatori o riferimenti.
    static func standsAlone(_ text: String) -> Bool {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "#") || $0 == UInt8(ascii: "@") || $0 == UInt8(ascii: "<") }) else { return true }
        return !text.contains(#/\b(?:let|set|show|import|include|context|counter|state|metadata|outline|bibliography|figure|footnote|numbering|query|locate|here)\b|@\p{L}|<\p{L}[\p{L}\p{N}_:.-]*>/#)
    }

    /// Formato della pagina e interruzioni contano solo quando si esporta.
    static func displayable(_ text: String) -> String {
        text.replacing(#/#pagebreak\([^()\n]*\)/#, with: "").replacing(#/(?m)^#set page\((?:[^()]|\([^()]*\))*\)/#, with: "")
    }

    /// Documento da esportare o stampare. `graph` dà il disegno di un grafico, in PDF.
    static func document(title: String, details: String, blocks: [MathPage.Block], results: [UUID: String], graph: [UUID: Data]) -> String {
        var out = "#set page(paper: \"a4\", margin: 2.2cm)\n" + style(Look(size: 11)) + "\n"
        if !title.isEmpty { out += "#text(size: 20pt, weight: \"bold\", \(literal(title)))\n\n" }
        if !details.isEmpty { out += "#text(\(literal(details)))\n\n" }
        for block in blocks where !block.isBlank {
            guard let g = block.graph else { out += answered(block.text, results[block.id]) + "\n\n"; continue }
            if let data = graph[block.id] {
                out += "#align(center, image(bytes((\(data.map(String.init).joined(separator: ",")),)), format: \"pdf\", width: 100%))\n"
            }
            out += g.items.filter { !$0.hidden && !$0.text.isEmpty }.filter { (try? GraphParser.parse($0.text)) != nil }.map(legend).joined(separator: " #h(1.5em) ") + "\n\n"
        }
        return out
    }

    /// Pallino del colore e formula. Se Typst non la leggerebbe (per esempio "xy", che per lui è un nome) resta come testo.
    private static func legend(_ item: GraphItem) -> String {
        let words = item.text.matches(of: #/[A-Za-z]{2,}/#).map { String($0.output) }
        let safe = words.allSatisfy { TypstReader.knows($0) || ["sen", "tg", "arctg", "arcsen", "cotg"].contains($0) }
        return "#box(circle(radius: 2.5pt, fill: rgb(\"\(lightColors[item.color % lightColors.count])\"))) " + (safe ? "$\(item.text)$" : "#raw(\(literal(item.text)))")
    }
    /// I colori delle curve nel tema chiaro.
    private static let lightColors = ["#0088ff", "#ff383c", "#34c759", "#ff8d28", "#cb30e0", "#00c3d0", "#ff2d55", "#6155f5"]

    /// Legge un file Typst. Da uno esportato da qui toglie ciò che l'app aggiunge da sé e riprende il titolo.
    static func parse(_ source: String, name: String) -> NoteDocument {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: preamble, with: ""), title = name
        if let m = text.prefixMatch(of: #/\s*#text\(size: 20pt, weight: "bold", "((?:[^"\\]|\\.)*)"\)/#) {
            title = String(m.1).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            text = String(text[m.range.upperBound...])
        }
        return NoteDocument(paragraphs: [Paragraph(.title, title)], math: MathPage(source: text))
    }

    private static let preamble = "#set text(lang: \"it\")\n\(helpers)\n\n"

    /// Il file Typst da usare altrove.
    static func file(title: String, details: String, page: MathPage) -> String {
        preamble + [title.isEmpty ? "" : "#text(size: 20pt, weight: \"bold\", \(literal(title)))", details.isEmpty ? "" : "#text(\(literal(details)))", page.source].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    /// Mette il risultato dopo l'uguale di `$ 2 + 3 = $`.
    static func answered(_ text: String, _ result: String?) -> String {
        guard let result, let end = text.lastIndex(of: "$") else { return text }
        return text[..<end] + result + " " + text[end...]
    }

    private static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}
