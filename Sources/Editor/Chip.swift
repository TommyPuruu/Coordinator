import AppKit

/// Come si mostra un collegamento: titolo di adesso, icona e colore.
struct ChipLook: Equatable {
    var title: String
    var symbol: String
    var color: NSColor?

    @MainActor init(_ link: Link, in library: Library?) {
        let note = link.file.flatMap { library?.note($0) }
        title = note?.displayTitle ?? link.title
        color = note?.iconTheme?.nsColor
        if let note { symbol = note.deleted == nil ? note.symbol?.name ?? note.document.kind.symbol : "trash" }
        else { symbol = link.isMail ? "envelope" : link.file == nil ? "link" : "questionmark.square.dashed" }
    }
}

/// Etichetta di un file o di un'email dentro il testo di una nota. Per il testo vale un solo carattere.
final class ChipCell: NSTextAttachmentCell {
    private let look: ChipLook
    private let tint: NSColor
    private let label: NSAttributedString
    private let side: CGFloat

    init(_ look: ChipLook, font: NSFont, theme: Theme) {
        self.look = look
        tint = look.color ?? theme.nsColor
        side = (font.pointSize * 1.15).rounded()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        label = NSAttributedString(string: look.title, attributes: [.font: NSFont.systemFont(ofSize: font.pointSize, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        super.init(textCell: "")
        setAccessibilityLabel(look.title)
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    static func attachment(_ look: ChipLook, font: NSFont, theme: Theme) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = ChipCell(look, font: font, theme: theme)
        return attachment
    }

    private var pad: CGFloat { (side * 0.4).rounded() }
    override nonisolated func cellSize() -> NSSize {
        MainActor.assumeIsolated { NSSize(width: min(380, ceil(label.size().width) + side + pad * 2 + 5), height: ceil(label.size().height) + 2) }
    }
    override nonisolated func cellBaselineOffset() -> NSPoint {
        MainActor.assumeIsolated { NSPoint(x: 0, y: ((label.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.descender ?? -3).rounded(.down) - 1) }
    }

    override func draw(withFrame frame: NSRect, in view: NSView?) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 0), xRadius: 5, yRadius: 5).fill()
        let box = NSRect(x: frame.minX + pad, y: frame.midY - side / 2, width: side, height: side)
        NSImage.symbol(look.symbol, tint, size: box.size).draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        label.draw(with: NSRect(x: box.maxX + 5, y: frame.minY + 1, width: frame.maxX - pad - box.maxX - 5, height: frame.height - 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
