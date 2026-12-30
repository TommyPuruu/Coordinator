import AppKit
import UniformTypeIdentifiers

@MainActor
enum Attachments {
    static let maxWidth: CGFloat = 520

    static func make(_ name: String, data: Data?) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: picture(name, data: data))
        return attachment
    }

    static func isImage(_ name: String) -> Bool {
        UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .image) == true
    }

    private static func picture(_ name: String, data: Data?) -> NSImage {
        if isImage(name), let data, let image = NSImage(data: data), image.size.width > 0 {
            let ratio = min(1, maxWidth / image.size.width, 640 / image.size.height)
            let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
            image.size = size
            let made = light(image, size, data)
            made.accessibilityDescription = name
            return made
        }
        return card(name, detail: data.map { ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file) } ?? "File non disponibile")
    }

    /// Una foto intera occupa in memoria decine di MB: nella nota ne basta una copia grande quanto lo schermo può mostrare.
    private static func light(_ image: NSImage, _ size: NSSize, _ data: Data) -> NSImage {
        let needed = max(size.width, size.height) * 2.5
        guard image.representations.count == 1, let whole = image.representations.first as? NSBitmapImageRep, CGFloat(max(whole.pixelsWide, whole.pixelsHigh)) > needed * 1.2,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1, let small = reduced(source, to: needed) else { return image }
        return NSImage(cgImage: small, size: size)
    }

    nonisolated static func reduced(_ source: CGImageSource, to pixels: CGFloat) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func card(_ name: String, detail: String) -> NSImage {
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        let icon = NSWorkspace.shared.icon(for: type)
        let image = NSImage(size: NSSize(width: 300, height: 60), flipped: true) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
            NSColor.quaternarySystemFill.setFill()
            shape.fill()
            NSColor.separatorColor.setStroke()
            shape.stroke()
            icon.draw(in: NSRect(x: 12, y: 12, width: 36, height: 36), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            (name as NSString).draw(in: NSRect(x: 58, y: 13, width: 230, height: 18), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            (detail as NSString).draw(in: NSRect(x: 58, y: 31, width: 230, height: 16), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
            return true
        }
        image.accessibilityDescription = name
        return image
    }
}
