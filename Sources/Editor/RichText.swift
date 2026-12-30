import AppKit

extension NSAttributedString.Key {
    static let block = NSAttributedString.Key("coordinator.block")
    static let inline = NSAttributedString.Key("coordinator.inline")
    static let file = NSAttributedString.Key("coordinator.file")
    static let folded = NSAttributedString.Key("coordinator.folded")
    /// Collegamento mostrato come etichetta. L'elemento grafico lo prepara `NoteTextView`.
    static let chip = NSAttributedString.Key("coordinator.chip")
}

/// Paragrafi nascosti sotto un titolo chiuso. Viaggiano come attributo del titolo, quindi annulla e copia li conservano.
final class Folded: NSObject {
    let paragraphs: [Paragraph]
    init(_ paragraphs: [Paragraph]) { self.paragraphs = paragraphs }
    override func isEqual(_ object: Any?) -> Bool { (object as? Folded)?.paragraphs == paragraphs }
    override var hash: Int { paragraphs.count }
}

extension Highlight {
    var base: NSColor {
        switch self {
        case .purple: .systemPurple
        case .pink: .systemPink
        case .orange: .systemOrange
        case .mint: .systemMint
        case .blue: .systemBlue
        }
    }

    private static func isLight(_ appearance: NSAppearance) -> Bool { appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }

    /// Fondo dell'evidenziatore. Leggero, così il testo resta vivo.
    var color: NSColor { base.withAlphaComponent(0.15) }

    /// Tinta piena sul tema scuro. Su quello chiaro è più scura, altrimenti menta e arancione non si leggono.
    var textColor: NSColor {
        let base = base
        return NSColor(name: nil) { appearance in
            var out = base
            appearance.performAsCurrentDrawingAppearance {
                let plain = base.usingColorSpace(.sRGB) ?? base
                out = Self.isLight(appearance) ? plain.blended(withFraction: 0.35, of: .black) ?? plain : plain
            }
            return out
        }
    }

    /// Pallino per menu e pannelli.
    var swatch: NSImage {
        let base = base
        return NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            base.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }
}

/// Cella che non disegna i propri bordi: la griglia la traccia NoteTextView, con gli angoli arrotondati.
/// Il colore del bordo resta impostato perché serve a chi incolla la tabella in un'altra app.
final class CellBlock: NSTextTableBlock {
    override func drawBackground(withFrame frame: NSRect, in view: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {}
}

/// Converte NoteDocument in testo formattato e viceversa. Le misure tipografiche stanno tutte qui.
@MainActor
enum RichText {
    static let indentStep: CGFloat = 24
    static let markerWidth: CGFloat = 24
    static let quoteInset: CGFloat = 10
    /// Spazio sopra la tabella, dove compare la maniglia della colonna.
    static let tableTopSpace: CGFloat = 20

    /// Dimensioni degli stili di testo di macOS.
    static func size(_ kind: Block.Kind) -> CGFloat {
        let style: NSFont.TextStyle = switch kind {
        case .title: .title1
        case .heading: .title2
        case .subheading: .title3
        default: .body
        }
        return NSFont.preferredFont(forTextStyle: style).pointSize - (kind == .mono ? 1 : 0)
    }

    static func font(_ kind: Block.Kind, _ style: Inline, scale: CGFloat) -> NSFont {
        let size = size(kind) * scale
        let weight: NSFont.Weight = switch kind {
        case .title: .bold
        case .heading, .subheading: style.bold ? .heavy : .semibold
        default: style.bold ? .bold : .regular
        }
        let font = kind == .mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        return style.italic ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }

    /// Distanza del testo dal margine, esclusa la larghezza dell'indicatore dell'elenco.
    static func leading(_ block: Block, scale: CGFloat) -> CGFloat {
        CGFloat(block.indent) * indentStep * scale + (block.quote ? quoteInset * scale : 0) + (block.kind == .mono ? 10 * scale : 0)
    }

    static func paragraphStyle(_ block: Block, table: NSTextTable?, scale: CGFloat) -> NSParagraphStyle {
        let s = NSMutableParagraphStyle()
        let x = leading(block, scale: scale) + (block.kind.isList ? markerWidth * scale : 0)
        s.firstLineHeadIndent = x
        s.headIndent = x
        s.lineSpacing = 1 * scale
        s.paragraphSpacing = (block.kind == .check ? 4 : block.kind.isHeading ? 3 : 2) * scale
        if block.kind == .heading || block.kind == .subheading { s.paragraphSpacingBefore = 5 * scale }
        s.alignment = switch block.align {
        case .natural: .natural
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        if let cell = block.cell, let table {
            let b = CellBlock(table: table, startingRow: cell.row, rowSpan: 1, startingColumn: cell.column, columnSpan: 1)
            b.setBorderColor(.tertiaryLabelColor)
            b.setWidth(1, type: .absoluteValueType, for: .border)
            for edge in [NSRectEdge.minY, .maxY] { b.setWidth(4, type: .absoluteValueType, for: .padding, edge: edge) }
            for edge in [NSRectEdge.minX, .maxX] { b.setWidth(5, type: .absoluteValueType, for: .padding, edge: edge) }
            s.paragraphSpacing = 0
            s.paragraphSpacingBefore = 0
            b.verticalAlignment = .topAlignment
            b.setContentWidth(100 / CGFloat(cell.columns), type: .percentageValueType)
            s.textBlocks = [b]
        }
        return s
    }

    static func attributes(_ block: Block, _ style: Inline, link: Any? = nil, table: NSTextTable?, scale: CGFloat) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [
            .block: block, .inline: style,
            .font: font(block.kind, style, scale: scale),
            .paragraphStyle: paragraphStyle(block, table: table, scale: scale),
            .foregroundColor: NSColor.labelColor,
        ]
        if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        // Il fondo lo disegna NoteTextView, con gli angoli arrotondati.
        if let highlight = style.highlight { a[.foregroundColor] = highlight.textColor }
        if let link { a[.link] = link }
        return a
    }

    static func newTable(columns: Int) -> NSTextTable {
        let t = NSTextTable()
        t.numberOfColumns = columns
        t.collapsesBorders = true
        t.setContentWidth(100, type: .percentageValueType)
        return t
    }

    /// `attachment` fornisce l'elemento grafico per un file. L'ultimo paragrafo non termina con un a capo.
    static func attributed(_ document: NoteDocument, scale: CGFloat, attachment: (String) -> NSTextAttachment) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var tables: [UUID: NSTextTable] = [:]
        let entries = document.visible
        for (i, entry) in entries.enumerated() {
            let p = entry.paragraph, start = out.length
            var table: NSTextTable?
            if let cell = p.block.cell {
                table = tables[cell.table] ?? newTable(columns: cell.columns)
                tables[cell.table] = table
            }
            for run in p.runs {
                var a = attributes(p.block, run.style, link: run.link, table: table, scale: scale)
                if let file = run.file {
                    a[.file] = file
                    a[.attachment] = attachment(file)
                    out.append(NSAttributedString(string: "\u{FFFC}", attributes: a))
                } else if let url = run.link, Link.isChip(url) {
                    a[.link] = nil
                    a[.chip] = Link(url: url, title: run.text)
                    out.append(NSAttributedString(string: "\u{FFFC}", attributes: a))
                } else {
                    out.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: a))
                }
            }
            if i < entries.count - 1 {
                out.append(NSAttributedString(string: "\n", attributes: attributes(p.block, Inline(), table: table, scale: scale)))
            }
            if !entry.hidden.isEmpty { out.addAttribute(.folded, value: Folded(entry.hidden), range: NSRange(location: start, length: out.length - start)) }
        }
        joinCells(out, NSRange(location: 0, length: out.length))
        return out
    }

    /// AppKit disegna una cella per ogni oggetto NSTextTableBlock: i paragrafi della stessa cella devono condividerlo.
    static func joinCells(_ text: NSMutableAttributedString, _ range: NSRange) {
        let ns = text.mutableString
        guard ns.length > 0, range.location < ns.length else { return }
        // Si parte dal paragrafo precedente a quello toccato, che può stare nella stessa cella.
        let first = ns.paragraphRange(for: NSRange(location: range.location, length: 0)).location
        var location = first == 0 ? 0 : ns.paragraphRange(for: NSRange(location: first - 1, length: 0)).location
        var last: (cell: Block.Cell, blocks: [NSTextBlock])?
        while location < ns.length {
            let p = ns.paragraphRange(for: NSRange(location: location, length: 0))
            let cell = (text.attribute(.block, at: p.location, effectiveRange: nil) as? Block)?.cell
            if location >= NSMaxRange(range), cell == nil || cell != last?.cell { return }
            if let cell, let style = text.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle {
                let blocks = cell == last?.cell ? last!.blocks : style.textBlocks
                let joined = style.mutableCopy() as! NSMutableParagraphStyle
                joined.textBlocks = blocks
                text.addAttribute(.paragraphStyle, value: joined, range: p)
                last = (cell, blocks)
            } else { last = nil }
            location = NSMaxRange(p)
        }
    }

    /// `tail` è il formato dell'ultimo paragrafo quando è vuoto, e quindi non ha caratteri a cui assegnarlo.
    static func document(_ text: NSAttributedString, tail: Block) -> NoteDocument {
        let ns = text.string as NSString
        var out: [Paragraph] = [], location = 0
        while location < ns.length {
            let full = ns.paragraphRange(for: NSRange(location: location, length: 0))
            var content = full
            if ns.character(at: NSMaxRange(full) - 1) == 10 { content.length -= 1 }
            var p = Paragraph(block: text.attribute(.block, at: full.location, effectiveRange: nil) as? Block ?? Block())
            let folded = text.attribute(.folded, at: full.location, effectiveRange: nil) as? Folded
            p.block.collapsed = folded != nil
            text.enumerateAttributes(in: content) { a, r, _ in
                let style = a[.inline] as? Inline ?? Inline()
                let link = (a[.link] as? URL)?.absoluteString ?? a[.link] as? String
                if let file = a[.file] as? String {
                    p.runs.append(Run(text: "", style: style, file: file))
                } else if let chip = a[.chip] as? Link, ns.substring(with: r) == "\u{FFFC}" {
                    p.runs.append(Run(text: chip.title, style: style, link: chip.url))
                } else {
                    let s = ns.substring(with: r).replacingOccurrences(of: "\u{FFFC}", with: "")
                    if s.isEmpty { return }
                    if let last = p.runs.last, last.file == nil, last.style == style, last.link == link { p.runs[p.runs.count - 1].text += s }
                    else { p.runs.append(Run(text: s, style: style, link: link)) }
                }
            }
            out.append(p)
            out += folded?.paragraphs ?? []
            location = NSMaxRange(full)
        }
        if ns.length == 0 || ns.character(at: ns.length - 1) == 10 { out.append(Paragraph(block: tail)) }
        return NoteDocument(paragraphs: out)
    }
}
