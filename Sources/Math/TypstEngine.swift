import Foundation
import PDFKit

/// Esegue il compilatore Typst incluso nell'app. Il testo passa solo dalla memoria: una nota protetta non lascia file su disco.
enum TypstEngine {
    /// Un pezzo composto. PDFKit non è dichiarato `Sendable`, ma dopo la creazione la pagina si legge soltanto.
    struct Page: @unchecked Sendable {
        let page: PDFPage
        /// Misura nella pagina. Il disegno sporge di `TypstSource.bleed` sopra e sotto.
        let size: CGSize
        /// Collegamenti, con l'origine in alto a sinistra.
        let links: [(CGRect, URL)]
        /// `#let`, `#set` e commenti non disegnano nulla: restano solo i margini.
        var isEmpty: Bool { size.height < 9 }

        init(_ page: PDFPage) {
            self.page = page
            let full = page.bounds(for: .mediaBox).size, size = CGSize(width: full.width, height: full.height - TypstSource.bleed * 2)
            self.size = size
            links = page.annotations.compactMap { note in
                note.url.map { (CGRect(x: note.bounds.minX, y: full.height - TypstSource.bleed - note.bounds.maxY, width: note.bounds.width, height: note.bounds.height), $0) }
            }
        }
    }

    struct Composition: Sendable {
        var pages: [String: Page] = [:]
        var problems: [String: String] = [:]
        /// Un errore che non appartiene a un blocco preciso.
        var failure: String?
    }

    /// Compone i pezzi. Quelli con un errore si saltano, così gli altri si vedono comunque.
    static func compose(_ slots: [TypstSource.Slot], _ look: TypstSource.Look) async -> Composition {
        var out = Composition()
        guard !slots.isEmpty else { return out }
        for _ in 0...min(slots.count, 40) {
            let (source, lines) = TypstSource.pages(slots, look, without: Set(out.problems.keys))
            let result = await run(source)
            if let data = result.pdf {
                guard let document = PDFDocument(data: data), document.pageCount == slots.count else { out.failure = "La pagina contiene un'impostazione che qui non si può mostrare."; return out }
                for (i, slot) in slots.enumerated() where out.problems[slot.key] == nil { out.pages[slot.key] = document.page(at: i).map(Page.init) }
                return out
            }
            let found = problems(result.log).compactMap { line, text in lines.lastIndex { $0 <= line }.map { (slots[$0].key, text) } }.filter { out.problems[$0.0] == nil }
            guard !found.isEmpty else { out.failure = result.log.split(separator: "\n").first.map(String.init) ?? "Typst non risponde."; return out }
            for (key, text) in found where out.problems[key] == nil { out.problems[key] = text }
        }
        return out
    }

    /// Righe e messaggi d'errore. Se l'errore nasce in una funzione dell'app, conta il punto in cui è stata usata.
    static func problems(_ log: String) -> [(line: Int, text: String)] {
        var out: [(Int, String)] = []
        for row in log.split(separator: "\n") {
            guard let m = row.firstMatch(of: #/^(?:.*\/)?<stdin>:(\d+):\d+: (error|help): (.*)$/#), let line = Int(m.1) else { continue }
            if m.2 == "error" { out.append((line, italian(String(m.3)))) }
            else if m.3.hasPrefix("error occurred"), let last = out.last { out[out.count - 1] = (max(last.0, line), last.1) }
        }
        return out
    }

    private static func italian(_ text: String) -> String {
        if let m = text.firstMatch(of: #/^unknown variable: (.+)$/#) { return "«\(m.1)» non esiste. Per scrivere una parola in una formula usa le virgolette." }
        let known = ["unclosed delimiter": "Manca un segno di chiusura.", "unclosed string": "Mancano le virgolette di chiusura.", "unexpected closing": "C'è un segno di chiusura di troppo.", "unexpected": "C'è un segno che qui non va.", "unclosed raw text": "Mancano i tre accenti di chiusura.",
                     "expected expression": "Manca qualcosa dopo questo segno.", "unknown font family": "Carattere non trovato."]
        return known.filter { text.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? "Typst: " + text
    }

    // MARK: Processo

    struct Output: Sendable { var pdf: Data?; var log: String }

    static var tool: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/typst") }

    /// Cartella vuota come radice (il testo non può leggere altri file) e caratteri di sistema da usare.
    /// Indicando solo questi, Typst risponde in circa 10 ms: cercandoli tutti ne servirebbero quasi 100.
    private static let folders: (root: URL, fonts: URL) = {
        let base = FileManager.default.temporaryDirectory.appending(path: "Coordinator-Typst"), root = base.appending(path: "vuota"), fonts = base.appending(path: "caratteri")
        for folder in [root, fonts] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["SFNS", "SFNSItalic", "SFNSMono", "SFNSMonoItalic"] {
            try? FileManager.default.createSymbolicLink(at: fonts.appending(path: name + ".ttf"), withDestinationURL: URL(filePath: "/System/Library/Fonts/\(name).ttf"))
        }
        return (root, fonts)
    }()

    /// Avvii del compilatore, per le misure.
    @MainActor static private(set) var runs = 0

    static func run(_ source: String) async -> Output {
        await count()
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: launch(source)) }
        }
    }

    @MainActor private static func count() { runs += 1 }

    private static func launch(_ source: String) -> Output {
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = tool
        process.arguments = ["compile", "--root", folders.root.path, "--ignore-system-fonts", "--font-path", folders.fonts.path, "--diagnostic-format", "short", "--format", "pdf", "-", "-"]
        process.currentDirectoryURL = folders.root
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // Se il processo finisce prima di leggere tutto, scrivere non deve chiudere l'app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return Output(log: "Typst non si avvia: \(error.localizedDescription)") }
        // Un documento che non finisce mai (o un pacchetto che non arriva dalla rete) non deve bloccare la pagina.
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: limit)
        let log = LogReader(errors.fileHandleForReading)
        try? input.fileHandleForWriting.write(contentsOf: Data(source.utf8))
        try? input.fileHandleForWriting.close()
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        limit.cancel()
        return Output(pdf: process.terminationStatus == 0 ? data : nil, log: process.terminationReason == .uncaughtSignal ? "La composizione è durata troppo ed è stata fermata." : log.text)
    }

    /// Legge gli errori mentre si legge il PDF: aspettare uno dei due per volta potrebbe bloccare entrambi.
    private final class LogReader: @unchecked Sendable {
        private let group = DispatchGroup()
        private var data = Data()
        init(_ handle: FileHandle) {
            DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in data = (try? handle.readToEnd()) ?? Data() }
        }
        var text: String { group.wait(); return String(decoding: data, as: UTF8.self) }
    }
}
