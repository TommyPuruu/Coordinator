import PDFKit
import SwiftUI

/// Il PDF di una pagina matematica, composto da Typst con i grafici in vettoriale. Serve per esportare, stampare e condividere.
struct MathPDF: Transferable, Sendable {
    let document: NoteDocument

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { page in
            guard let data = await make(page.document).data else { throw CocoaError(.fileWriteUnknown) }
            return data
        }.suggestedFileName { ($0.document.paragraphs.first?.text).flatMap { $0.isEmpty ? nil : $0 + ".pdf" } ?? "Pagina matematica.pdf" }
    }

    @MainActor static func make(_ document: NoteDocument) async -> (data: Data?, problem: String?) {
        let blocks = document.math?.blocks ?? [], results = MathSolver.results(blocks)
        // Un errore in un blocco impedirebbe di comporre tutta la pagina: quei blocchi si lasciano fuori e lo si dice.
        let slots = blocks.filter { $0.graph == nil && !$0.isBlank }.map { TypstSource.Slot(key: $0.id.uuidString, text: TypstSource.answered($0.text, results[$0.id])) }
        let broken = await TypstEngine.compose(slots, TypstSource.Look()).problems
        var pictures: [UUID: Data] = [:]
        for block in blocks { if let graph = block.graph { pictures[block.id] = await picture(graph) } }
        let title = document.paragraphs.first?.text ?? "", details = document.paragraphs.dropFirst().map(\.text).joined(separator: "\n")
        let source = TypstSource.document(title: title, details: details, blocks: blocks.filter { broken[$0.id.uuidString] == nil }, results: results, graph: pictures)
        let made = await TypstEngine.run(source)
        guard let data = made.pdf else { return (nil, "Impossibile creare il PDF. " + (TypstEngine.problems(made.log).first?.text ?? made.log)) }
        return (data, broken.isEmpty ? nil : broken.count == 1 ? "Un blocco contiene un errore e non è nel PDF." : "\(broken.count) blocchi contengono errori e non sono nel PDF.")
    }

    @MainActor private static func picture(_ graph: GraphDocument) async -> Data? {
        guard graph.items.contains(where: { !$0.text.isEmpty }) else { return nil }
        let size = CGSize(width: 620, height: 300)
        var graph = graph
        graph.window = graph.moved ? graph.window(in: size) : await GraphEngine.fitted(graph, size: size)
        let scene = await GraphEngine.build(graph, size: size)
        let renderer = ImageRenderer(content: GraphPlot(document: graph, window: .constant(graph.window), ready: scene).frame(width: size.width, height: size.height).background(.white).environment(\.colorScheme, .light))
        let data = NSMutableData()
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        return data.length > 0 ? data as Data : nil
    }
}
