import XCTest
@testable import Coordinator

/// Genera l'archivio dimostrativo. Si attiva solo con TEST_RUNNER_COORDINATOR_SHOWCASE (vedi showcase.sh).
@MainActor
final class ShowcaseTests: XCTestCase {
    private func run(_ text: String, link: String? = nil, _ edit: (inout Inline) -> Void = { _ in }) -> Run {
        var r = Run(text: text, link: link); edit(&r.style); return r
    }
    private func block(_ kind: Block.Kind, _ text: String, _ edit: (inout Block) -> Void) -> Paragraph {
        var p = Paragraph(kind, text); edit(&p.block); return p
    }
    private func table(_ rows: [[String]]) -> [Paragraph] {
        let id = UUID()
        return rows.enumerated().flatMap { r, row in row.enumerated().map { c, text in
            Paragraph(block: Block(cell: .init(table: id, row: r, column: c, columns: row.count)), runs: [run(text) { $0.bold = r == 0 }])
        } }
    }

    func testBuildShowcase() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["COORDINATOR_SHOWCASE"], let media = env["COORDINATOR_MEDIA"] else { throw XCTSkip("Solo su richiesta") }
        let lib = Library(root: URL(fileURLWithPath: path, isDirectory: true))
        try XCTSkipIf(!lib.notes.isEmpty, "Archivio già presente")

        let work = lib.addFolder("Lavoro"), home = lib.addFolder("Casa")
        let clients = lib.addFolder("Clienti", parent: work)
        let rule = SmartRule([SmartFilter(.checklists)])
        lib.addFolder("Con checklist", rule: rule)

        let main = lib.addNote()
        var files: [String] = []
        for name in ["immagine.png", "documento.txt", "audio.m4a"] {
            let data = try Data(contentsOf: URL(fileURLWithPath: media).appending(path: name))
            files.append(try XCTUnwrap(lib.addFile(data, named: name, to: main)))
        }
        var p: [Paragraph] = [
            Paragraph(.title, "Tutti i formati"),
            Paragraph(.body, "Ogni sezione mostra un comando. Prova a modificarla. #prova #formati"),
            Paragraph(.heading, "Stili del testo"),
            Paragraph(.subheading, "Sottointestazione"),
            Paragraph(.body, "Corpo del testo"),
            Paragraph(.mono, "let testo = \"monospaziato\""),
            Paragraph(.mono, "print(testo)"),
            Paragraph(.heading, "Carattere"),
            Paragraph(runs: [run("Grassetto") { $0.bold = true }, run(", "), run("corsivo") { $0.italic = true }, run(", "),
                             run("sottolineato") { $0.underline = true }, run(", "), run("barrato") { $0.strike = true }, run(", "),
                             run("tutti insieme") { $0.bold = true; $0.italic = true; $0.underline = true; $0.strike = true }]),
            Paragraph(runs: Highlight.allCases.flatMap { color in [run(color.label) { $0.highlight = color }, run("  ")] }),
            Paragraph(runs: [run("Un link: "), run("example.com", link: "https://example.com")]),
            Paragraph(.heading, "Checklist"),
            block(.check, "Voce completata") { $0.checked = true },
            Paragraph(.check, "Voce da fare"),
            block(.check, "Voce rientrata completata") { $0.indent = 1; $0.checked = true },
            block(.check, "Voce rientrata da fare") { $0.indent = 1 },
            Paragraph(.heading, "Elenchi"),
            Paragraph(.bullet, "Elenco puntato"),
            block(.bullet, "Secondo livello") { $0.indent = 1 },
            Paragraph(.dash, "Elenco con trattini"),
            block(.dash, "Secondo livello") { $0.indent = 1 },
            Paragraph(.number, "Elenco numerato"),
            Paragraph(.number, "Il numero si aggiorna da solo"),
            block(.number, "Riparte da uno al secondo livello") { $0.indent = 1 },
            Paragraph(.number, "Poi riprende"),
            Paragraph(.heading, "Citazione e allineamento"),
            block(.body, "Un paragrafo citato, con la barra a sinistra.") { $0.quote = true },
            block(.body, "Al centro") { $0.align = .center },
            block(.body, "A destra") { $0.align = .right },
            block(.body, "Testo giustificato: quando il paragrafo occupa più righe, gli spazi tra le parole si allargano e i due margini restano allineati, tranne che nell'ultima riga.") { $0.align = .justified },
            Paragraph(.heading, "Tabella"),
        ]
        p += table([["Voce", "Quantità", "Prezzo"], ["Quaderni", "3", "7,50 €"], ["Penne", "10", "12,00 €"]])
        p += [Paragraph(.body, "Clicca in una cella: compaiono le maniglie di riga e colonna."), Paragraph(.heading, "Allegati")]
        p += files.map { Paragraph(runs: [Run(text: "", file: $0)]) }
        p.append(Paragraph(.body, "Doppio clic su un allegato per aprirlo."))
        lib.setDocument(NoteDocument(paragraphs: p), for: main)
        lib.togglePin([main])

        lib.addNote(in: home, document: NoteDocument(paragraphs: [Paragraph(.title, "Spesa"), block(.check, "Pane") { $0.checked = true }, Paragraph(.check, "Latte"), Paragraph(.check, "Mele"), Paragraph(.body, "#casa")]))
        lib.addNote(in: clients, document: NoteDocument(paragraphs: [Paragraph(.title, "Chiamata con il cliente"), Paragraph(.body, "Inviare il preventivo entro giovedì. #lavoro")]))
        lib.trash([lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Nota eliminata"), Paragraph(.body, "Dal menu contestuale puoi ripristinarla.")]))])
        let secret = lib.addNote(in: work, document: NoteDocument(paragraphs: [Paragraph(.title, "Nota protetta (password: prova)"), Paragraph(.body, "Questo testo è cifrato sul disco.")]))
        lib.createPassword("prova")
        lib.setLocked(true, for: secret)

        XCTAssertNil(lib.failure)
        let again = Library(root: lib.root)
        XCTAssertEqual(again.notes.count, 5)
        XCTAssertEqual(again.note(main)?.document, NoteDocument(paragraphs: p))
        XCTAssertTrue(Export.writePDF(try XCTUnwrap(again.note(main)), again, to: URL(fileURLWithPath: media).appending(path: "formati.pdf")))
        let view = NoteTextView.make()
        view.load(NoteDocument(paragraphs: p))
        XCTAssertEqual(view.document, NoteDocument(paragraphs: p))
    }
}
