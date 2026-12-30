import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum Export {
    private static func operation(_ note: Note, _ library: Library, info: NSPrintInfo) -> NSPrintOperation {
        info.topMargin = 48; info.bottomMargin = 48; info.leftMargin = 48; info.rightMargin = 48
        info.isVerticallyCentered = false
        let width = info.paperSize.width - 96
        let view = NoteTextView.make(width: width)
        view.appearance = NSAppearance(named: .aqua)
        view.textContainerInset = .zero
        view.loadAttachment = { Attachments.make($0, data: library.fileData($0, in: note.id)) }
        view.load(note.document.flattened)
        if let container = view.textContainer { view.layoutManager?.ensureLayout(for: container) }
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = note.displayTitle
        return operation
    }

    static func print(_ note: Note, _ library: Library) {
        guard note.document.kind != .math else {
            withMathPDF(note, library) { data in
                PDFDocument(data: data)?.printOperation(for: NSPrintInfo.shared.copy() as? NSPrintInfo, scalingMode: .pageScaleToFit, autoRotate: true)?.run()
            }
            return
        }
        operation(note, library, info: NSPrintInfo.shared.copy() as! NSPrintInfo).run()
    }

    private static func destination(_ note: Note, _ type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = note.displayTitle.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func pdf(_ note: Note, _ library: Library) {
        guard let url = destination(note, .pdf) else { return }
        guard note.document.kind != .math else {
            withMathPDF(note, library) { data in
                do { try data.write(to: url, options: .atomic) } catch { library.failure = "Impossibile creare il PDF: \(error.localizedDescription)" }
            }
            return
        }
        if !writePDF(note, library, to: url) { library.failure = "Impossibile creare il PDF." }
    }

    static func writePDF(_ note: Note, _ library: Library, to url: URL) -> Bool {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let op = operation(note, library, info: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        return op.run()
    }

    private static func withMathPDF(_ note: Note, _ library: Library, _ use: @escaping @MainActor (Data) -> Void) {
        Task {
            let made = await MathPDF.make(note.document)
            if let data = made.data { use(data) }
            if let problem = made.problem { library.failure = problem }
        }
    }

    /// Markdown, oppure Typst per una pagina matematica.
    static func text(_ note: Note, _ library: Library) {
        guard let url = destination(note, UTType(filenameExtension: note.document.kind == .math ? "typ" : "md") ?? .plainText) else { return }
        do { try source(note.document).write(to: url, atomically: true, encoding: .utf8) }
        catch { library.failure = "Impossibile esportare: \(error.localizedDescription)" }
    }

    static func source(_ document: NoteDocument) -> String {
        guard let math = document.math else { return Markdown.export(document) }
        return TypstSource.file(title: document.paragraphs.first?.text ?? "", details: document.paragraphs.dropFirst().map(\.text).joined(separator: "\n"), page: math)
    }

    static func importFiles(into folder: UUID?, _ library: Library) -> UUID? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText] + ["md", "typ"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Importa"
        guard panel.runModal() == .OK else { return nil }
        var last: UUID?
        for url in panel.urls {
            guard let source = try? String(contentsOf: url, encoding: .utf8) else {
                library.failure = "«\(url.lastPathComponent)» non è un file di testo UTF-8."
                continue
            }
            last = library.addNote(in: folder, document: url.pathExtension.lowercased() == "typ" ? TypstSource.parse(source, name: url.deletingPathExtension().lastPathComponent) : Markdown.parse(source))
        }
        return last
    }
}
