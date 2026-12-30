import AppKit
import XCTest
@testable import Coordinator

/// ⌘Z come arriva dal menu: attraverso la finestra e il primo responder, con i gruppi di annullamento chiusi dal ciclo eventi.
@MainActor
final class UndoTests: XCTestCase {
    private var window: NSWindow!

    private func controller(_ paragraphs: [Paragraph]) -> (EditorController, Library) {
        let lib = Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let id = lib.addNote(document: NoteDocument(paragraphs: paragraphs))
        let c = EditorController(noteID: id, library: lib, scale: 1)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(c.view)
        window.makeFirstResponder(c.view)
        return (c, lib)
    }
    /// Sospende il test: il ciclo eventi dell'app riprende e chiude il gruppo di annullamento, come tra due azioni dell'utente.
    private func spin(_ s: Double = 0.03) async {
        try? await Task.sleep(for: .seconds(s))
    }
    private func undo() async {
        window.firstResponder?.tryToPerform(#selector(NoteTextView.undo(_:)), with: nil)
        await spin()
    }

    func testUndoTable() async {
        for paragraphs in [
            [Paragraph(.title, "T"), Paragraph(.body, "uno"), Paragraph(.body, "due")],
            [Paragraph(.title, "T"), Paragraph(block: Block())],
            [Paragraph(.title, "")],
            [Paragraph(.title, "T"), Paragraph(block: Block()), Paragraph(.body, "due")],
        ] {
            for wait in [0.02, 0.5] {
                let (c, _) = controller(paragraphs)
                c.view.setSelectedRange(NSRange(location: min(2, c.view.string.utf16.count), length: 0))
                await spin()
                c.view.insertTable()
                await spin(wait)
                XCTAssertTrue(c.view.document.paragraphs.contains { $0.block.cell != nil })
                await undo()
                XCTAssertEqual(c.view.document.paragraphs, paragraphs, "attesa \(wait)")
            }
        }
    }

    func testUndoTypingThenTable() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(block: Block())])
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertText("ciao", replacementRange: NSRange(location: NSNotFound, length: 0)); await spin()
        c.view.insertTable(); await spin()
        c.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0)); await spin()
        await undo()
        XCTAssertEqual(c.view.document.paragraphs.filter { $0.block.cell != nil }.map(\.text).joined(), "")
        await undo()
        XCTAssertFalse(c.view.document.paragraphs.contains { $0.block.cell != nil })
        XCTAssertEqual(c.view.string, "T\nciao")
    }

    func testKindAtEndOfLastLine() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.body, "uno")])
        c.view.setSelectedRange(NSRange(location: 5, length: 0))
        c.view.setKind(.heading)
        XCTAssertEqual(c.view.document.paragraphs.map(\.block.kind), [.title, .heading])
        await undo()
        XCTAssertEqual(c.view.document.paragraphs.map(\.block.kind), [.title, .body])
    }

    func testUndoEveryCommand() async {
        let source = [Paragraph(.title, "T"), Paragraph(.check, "uno"), Paragraph(.body, "due tre"), Paragraph(.body, "fine")]
        let commands: [(String, (NoteTextView) -> Void)] = [
            ("titolo", { $0.setKind(.heading) }), ("elenco", { $0.setKind(.bullet) }), ("grassetto", { $0.changeInline { $0.bold = true } }),
            ("evidenzia", { $0.changeInline { $0.highlight = .mint } }), ("link", { $0.setLink("https://example.com") }), ("citazione", { $0.changeBlocks { $0.quote = true } }),
            ("tabella", { $0.insertTable() }), ("linea", { $0.insertDivider() }), ("sposta", { $0.moveItem(-1) }), ("spunte", { $0.editChecklist(.checkAll) }),
            ("a capo", { $0.insertNewline(nil) }), ("cancella", { $0.deleteBackward(nil) }), ("testo", { $0.insertText("ab", replacementRange: NSRange(location: NSNotFound, length: 0)) }),
        ]
        for (name, run) in commands {
            let (c, _) = controller(source)
            c.view.setSelectedRange(NSRange(location: 6, length: 3))
            run(c.view); await spin(0.001)
            let changed = c.view.document
            XCTAssertNotEqual(changed.paragraphs, source, name)
            await undo()
            XCTAssertEqual(c.view.document.paragraphs, source, name)
            c.view.redo(nil)
            XCTAssertEqual(c.view.document, changed, name)
        }
    }

    func testRedoTable() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.body, "uno")])
        c.view.insertTable(); await spin()
        let table = c.view.document
        await undo()
        c.view.redo(nil); await spin()
        XCTAssertEqual(c.view.document, table)
    }

    func testSections() async {
        let source = [Paragraph(.title, "T"), Paragraph(.heading, "A"), Paragraph(.body, "a1"), Paragraph(.subheading, "A.1"), Paragraph(.check, "a2"),
                      Paragraph(.heading, "B"), Paragraph(.body, "b1")]
        let (c, _) = controller(source)
        c.view.toggleSection(at: 2); await spin()
        XCTAssertEqual(c.view.string, "T\nA\nB\nb1")
        XCTAssertEqual(c.view.document.paragraphs.map(\.text), source.map(\.text))
        // Il testo nascosto resta salvato e la sezione è ancora chiusa quando si riapre la nota.
        let copy = NoteTextView.make()
        copy.load(c.view.document)
        XCTAssertEqual(copy.string, "T\nA\nB\nb1")
        // Scrivere all'inizio del titolo o cancellare a capo non deve perdere il contenuto.
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0)); await spin()
        XCTAssertEqual(c.view.document.paragraphs.count, source.count)
        c.view.setSelectedRange(NSRange(location: 5, length: 0))
        c.view.deleteBackward(nil); await spin()
        XCTAssertEqual(c.view.document.paragraphs.map(\.text).filter { $0 == "a2" }.count, 1)
        c.view.setAllSections(collapsed: true); await spin()
        XCTAssertEqual(c.view.string, "T\nXA\nB")
        c.view.setAllSections(collapsed: false); await spin()
        XCTAssertEqual(c.view.document.paragraphs.map(\.text), ["T", "XA", "a1", "A.1", "a2", "B", "b1"])
        // Una modifica sotto una sezione chiusa deve finire nel paragrafo giusto.
        c.view.toggleSection(at: 2); await spin()
        c.view.setSelectedRange(NSRange(location: c.view.string.utf16.count, length: 0))
        c.view.insertTable(rows: 1, columns: 1); await spin()
        XCTAssertEqual(c.view.document.paragraphs.firstIndex { $0.block.cell != nil }, 7)
        await undo()
        XCTAssertEqual(c.view.string, "T\nXA\nB\nb1")
    }

    func testEnterOnClosedHeadingOpensIt() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.heading, "A"), Paragraph(.body, "a1")])
        c.view.toggleSection(at: 2); await spin()
        c.view.setSelectedRange(NSRange(location: 3, length: 0))
        c.view.insertNewline(nil); await spin()
        XCTAssertEqual(c.view.string, "T\nA\n\na1")
    }

    func testMoveItemAndDivider() async {
        var child = Paragraph(.check, "a1"); child.block.indent = 1
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.check, "a"), child, Paragraph(.check, "b")])
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.moveItem(1); await spin()
        XCTAssertEqual(c.view.string, "T\nb\na\na1")
        c.view.moveItem(-1); await spin()
        XCTAssertEqual(c.view.string, "T\na\na1\nb")
        c.view.setSelectedRange(NSRange(location: c.view.string.utf16.count, length: 0))
        c.view.insertDivider(); await spin()
        XCTAssertEqual(c.view.document.paragraphs.suffix(2).map(\.block.kind), [.divider, .body])
        XCTAssertTrue(Markdown.export(c.view.document).contains("---"))
        await undo()
        XCTAssertEqual(c.view.string, "T\na\na1\nb")
    }

    func testClickOnArrowClosesAndOpens() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.heading, "A"), Paragraph(.body, "a1")])
        c.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        c.view.layoutManager?.ensureLayout(for: c.view.textContainer!)
        let line = c.view.firstRect(forCharacterRange: NSRange(location: 2, length: 1), actualRange: nil)
        let text = window.convertPoint(fromScreen: NSPoint(x: line.minX, y: line.midY))
        func click(_ dx: CGFloat) {
            let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: text.x + dx, y: text.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            c.view.mouseDown(with: e)
        }
        click(-14); await spin()
        XCTAssertEqual(c.view.string, "T\nA")
        click(-14); await spin()
        XCTAssertEqual(c.view.string, "T\nA\na1")
    }

    func testOldHighlightColorsStillOpen() throws {
        for (old, new) in [("amber", Highlight.orange), ("coral", .pink), ("mint", .mint), ("sky", .blue), ("lilac", .purple), ("blue", .blue)] {
            XCTAssertEqual(try JSONDecoder().decode([Highlight].self, from: Data("[\"\(old)\"]".utf8)), [new])
        }
    }

    func testNoteIcon() throws {
        for icon in NoteIcon.allCases { XCTAssertNotNil(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil), icon.rawValue) }
        XCTAssertEqual(NoteIcon.Group.allCases.flatMap(\.icons), NoteIcon.allCases, "ogni icona sta in un solo gruppo")
        XCTAssertEqual(Set(NoteIcon.allCases.map(\.label)).count, NoteIcon.allCases.count)
        let (c, lib) = controller([Paragraph(.title, "T"), Paragraph(.body, "a")])
        let modified = lib.note(c.noteID)?.modified
        lib.setIcon(.food, for: [c.noteID])
        XCTAssertEqual(Library(root: lib.root).note(c.noteID)?.noteIcon, .food, "resta dopo la riapertura")
        XCTAssertEqual(lib.note(c.noteID)?.modified, modified)
        XCTAssertEqual(lib.note(try XCTUnwrap(lib.duplicate(c.noteID)))?.noteIcon, .food)
        // Un simbolo sconosciuto non deve far perdere la nota.
        var note = try XCTUnwrap(lib.note(c.noteID))
        note.icon = "simbolo.futuro"
        XCTAssertNil(try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note)).noteIcon)
        // Il clic nel margine apre la scelta e non sposta il cursore.
        var asked: NSRect?
        c.view.chooseIcon = { asked = $0 }
        c.view.setSelectedRange(NSRange(location: 3, length: 0))
        let box = try XCTUnwrap(c.view.iconRect())
        XCTAssertGreaterThanOrEqual(box.minX, 0)
        click(c.view, NSPoint(x: box.midX, y: box.midY))
        XCTAssertEqual(asked, box)
        XCTAssertEqual(c.view.selectedRange().location, 3)
    }

    /// L'icona sposta soltanto il titolo: testo, margini e contenuto restano dove sono.
    func testIconMovesOnlyTheTitle() throws {
        let (c, lib) = controller([Paragraph(.title, "Titolo"), Paragraph(.body, "testo"), Paragraph(.check, "voce")])
        func x(_ location: Int) -> CGFloat {
            let lm = c.view.layoutManager!
            lm.ensureLayout(for: c.view.textContainer!)
            return lm.boundingRect(forGlyphRange: NSRange(location: location, length: 1), in: c.view.textContainer!).minX
        }
        let before = [x(0), x(7), x(13)], document = c.view.document, inset = c.view.textContainerInset
        c.view.icon = .graph
        XCTAssertGreaterThan(x(0), before[0] + 20)
        XCTAssertEqual([x(7), x(13)], [before[1], before[2]])
        XCTAssertEqual(c.view.textContainerInset, inset)
        XCTAssertEqual(c.view.document, document)
        // L'icona parte dal bordo del testo, non dal margine.
        XCTAssertEqual(try XCTUnwrap(c.view.iconRect()).minX, before[1] + c.view.textContainerOrigin.x, accuracy: 0.5)
        // Lo spazio resta anche scrivendo nel titolo e quando il titolo è vuoto.
        let shifted = x(0)
        c.view.setSelectedRange(NSRange(location: 6, length: 0))
        c.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(x(0), shifted)
        c.view.icon = nil
        XCTAssertEqual(x(0), before[0])
        lib.setIcon(.graph, for: [c.noteID]); lib.setIconColor(.red, for: [c.noteID])
        XCTAssertEqual(Library(root: lib.root).note(c.noteID)?.iconTheme, .red)
        XCTAssertEqual(lib.note(try XCTUnwrap(lib.duplicate(c.noteID)))?.iconTheme, .red)
    }

    func testIconOnEmptyNote() throws {
        let (c, _) = controller([Paragraph(block: Block(kind: .title))])
        c.view.icon = .star
        let style = try XCTUnwrap(c.view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertGreaterThan(style.firstLineHeadIndent, 20)
        XCTAssertNotNil(c.view.iconRect())
    }

    private func color(_ view: NoteTextView, _ word: String) -> NSColor? {
        let r = (view.string as NSString).range(of: word)
        return r.location == NSNotFound ? nil : view.textStorage?.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor
    }

    func testCodeColors() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.mono, "let testo = \"ciao\" // nota"), Paragraph(.mono, "/* due"), Paragraph(.mono, "return */ return 42"), Paragraph(.body, "let fuori")])
        let before = c.view.document
        c.view.setSelectedRange(NSRange(location: 4, length: 0))
        XCTAssertEqual(color(c.view, "let"), .labelColor)
        c.view.setLanguage(.swift); await spin()
        XCTAssertEqual(c.language, .swift)
        XCTAssertEqual(color(c.view, "let testo"), CodeToken.keyword.color)
        XCTAssertEqual(color(c.view, "testo"), .labelColor)
        XCTAssertEqual(color(c.view, "\"ciao\""), CodeToken.string.color)
        XCTAssertEqual(color(c.view, "// nota"), CodeToken.comment.color)
        XCTAssertEqual(color(c.view, "return */"), CodeToken.comment.color, "commento su due righe")
        XCTAssertEqual(color(c.view, "return 42"), CodeToken.keyword.color)
        XCTAssertEqual(color(c.view, "42"), CodeToken.number.color)
        XCTAssertEqual(color(c.view, "let fuori"), .labelColor)
        // Chiudere prima il commento ricolora anche la riga sotto.
        let open = (c.view.string as NSString).range(of: "/* due")
        c.view.setSelectedRange(NSRange(location: NSMaxRange(open), length: 0))
        c.view.insertText(" */", replacementRange: NSRange(location: NSNotFound, length: 0)); await spin()
        XCTAssertEqual(color(c.view, "return */"), CodeToken.keyword.color)
        // Una riga nuova eredita il linguaggio.
        c.view.insertNewline(nil); await spin()
        XCTAssertEqual(c.view.currentBlock.codeLanguage, .swift)
        for _ in 0..<3 { await undo() }
        XCTAssertEqual(c.view.document, before)
    }

    /// Un clic sul nome nell'angolo apre il menu; la voce scelta vale per tutto il riquadro.
    func testLanguageLabelOpensMenu() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.mono, "let a"), Paragraph(.mono, "let b"), Paragraph(.body, "fine")])
        XCTAssertTrue(c.view.languageLabelRects().isEmpty, "senza linguaggio il nome compare solo col puntatore o il cursore")
        c.view.setSelectedRange(NSRange(location: 3, length: 0))
        c.view.setLanguage(.python); await spin()
        c.view.setSelectedRange(NSRange(location: 0, length: 0))
        guard let label = c.view.languageLabelRects().first else { return XCTFail("nome assente") }
        var titles: [String] = [], checked: [String] = []
        c.view.showMenu = { menu, _ in
            titles = menu.items.map(\.title)
            checked = menu.items.filter { $0.state == .on }.map(\.title)
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Swift"))
        }
        click(c.view, NSPoint(x: label.midX, y: label.midY)); await spin()
        XCTAssertEqual(titles.count, CodeLanguage.allCases.count + 2)
        XCTAssertEqual(checked, ["Python"])
        XCTAssertEqual(c.view.document.paragraphs.map(\.block.codeLanguage), [nil, .swift, .swift, nil])
        XCTAssertEqual(c.view.selectedRange().location, 0, "il cursore non si sposta")
    }

    /// Ogni tinta deve restare leggibile in chiaro e in scuro.
    func testColorsAreReadable() {
        func parts(_ c: NSColor) -> [CGFloat] { let s = c.usingColorSpace(.sRGB)!; return [s.redComponent, s.greenComponent, s.blueComponent] }
        func light(_ c: [CGFloat]) -> CGFloat { zip(c.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + $1.0 * $1.1 } }
        func ratio(_ a: [CGFloat], _ b: [CGFloat]) -> CGFloat { (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05) }
        func over(_ c: NSColor, _ back: [CGFloat]) -> [CGFloat] { let a = c.usingColorSpace(.sRGB)!.alphaComponent; return zip(parts(c), back).map { $0 * a + $1 * (1 - a) } }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let page = parts(.textBackgroundColor), box = over(.systemFill, page), mode = name.rawValue
                for t in Theme.allCases {
                    XCTAssertGreaterThan(ratio(parts(t.textColor), page), 3.9, "link \(t) \(mode)")
                    XCTAssertGreaterThan(ratio(over(.labelColor, parts(t.textSelection)), parts(t.textSelection)), 3.3, "testo selezionato \(t) \(mode)")
                    XCTAssertGreaterThan(ratio(parts(t.textSelection), page), 1.1, "selezione visibile \(t) \(mode)")
                    // Sul giallo macOS scrive comunque in bianco.
                    if t != .yellow { XCTAssertGreaterThan(ratio([1, 1, 1], parts(t.selection)), 3.2, "riga \(t) \(mode)") }
                }
                for h in Highlight.allCases { XCTAssertGreaterThan(ratio(parts(h.textColor), over(h.color, page)), 3, "evidenziatore \(h) \(mode)") }
                for c in CodeToken.allCases { XCTAssertGreaterThan(ratio(parts(c.color), box), 3.5, "codice \(c) \(mode)") }
            }
        }
    }

    func testEveryLanguage() throws {
        let samples: [(CodeLanguage, String, String, CodeToken)] = [
            (.swift, "@State var x", "@State", .attribute), (.python, "def somma(a): # c'è", "# c'è", .comment), (.python, "x = f\"a # b\"", "f\"a # b\"", .string),
            (.javascript, "const a = `x`", "`x`", .string), (.typescript, "let a: number", "number", .type), (.java, "public class Casa", "Casa", .type),
            (.kotlin, "fun main()", "fun", .keyword), (.c, "#include <a.h>", "#include", .attribute), (.cpp, "std::vector<int> v", "int", .type), (.csharp, "using System;", "using", .keyword),
            (.go, "func main()", "main", .function), (.rust, "fn f<'a>(x: &'a str)", "str", .type), (.php, "$nome = 1;", "$nome", .attribute), (.php, "# nota", "# nota", .comment), (.ruby, "def ciao", "def", .keyword),
            (.html, "<a href=\"x\">let</a>", "href", .attribute), (.css, "p { color: #fff; }", "color", .attribute), (.css, "p { color: #fff; }", "#fff", .number),
            (.json, "{\"a\": \"b\"}", "\"a\"", .attribute), (.json, "{\"a\": \"b\"}", "\"b\"", .string), (.sql, "select * from note", "from", .keyword),
            (.bash, "echo $HOME", "$HOME", .type), (.r, "x <- c(1)", "<-", .keyword), (.matlab, "y = x' + 1; % nota", "% nota", .comment), (.latex, "\\frac{1}{2}", "\\frac", .keyword),
        ]
        XCTAssertEqual(Set(samples.map(\.0)), Set(CodeLanguage.allCases))
        for (language, code, piece, token) in samples {
            let found = CodeColors.tokens(in: code, language).map { ($0.0, (code as NSString).substring(with: $0.1)) }
            XCTAssertTrue(found.contains { $0.0 == token && $0.1 == piece }, "\(language.label): \(found)")
        }
        // Un file lungo si colora in fretta.
        let long = String(repeating: "let a = \"b\" // c\nfunc f() { return 1 }\n", count: 1500), start = Date.now
        _ = CodeColors.tokens(in: long, .swift)
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 1)
    }

    func testLanguageInMarkdownAndOldNotes() throws {
        let document = Markdown.parse("```py\nprint(1)\n```\n\n```\ntesto\n```")
        XCTAssertEqual(document.paragraphs.first?.block.codeLanguage, .python)
        XCTAssertNil(document.paragraphs.last { $0.block.kind == .mono }?.block.codeLanguage)
        XCTAssertTrue(Markdown.export(document).hasPrefix("```python\nprint(1)\n```"))
        XCTAssertNil(try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"mono"}"#.utf8)).codeLanguage)
        XCTAssertNil(try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"mono","language":"futuro"}"#.utf8)).codeLanguage)
    }

    /// Una sola barra per le righe vicine, più alta del testo, e testo pieno a 10 punti.
    func testQuoteLooksLikeNotes() {
        func quote(_ s: String) -> Paragraph { var p = Paragraph(.body, s); p.block.quote = true; return p }
        let (c, _) = controller([Paragraph(.title, "T"), quote("una"), quote("due"), Paragraph(.body, "a"), quote("tre")])
        c.view.layoutManager?.ensureLayout(for: c.view.textContainer!)
        let bars = c.view.quoteBars(in: NSRange(location: 0, length: c.view.string.utf16.count))
        XCTAssertEqual(bars.count, 2)
        XCTAssertEqual(bars[1].height, 21, accuracy: 1.5)
        XCTAssertGreaterThan(bars[0].height, 35)
        XCTAssertEqual(bars[0].width, 3)
        XCTAssertEqual(color(c.view, "una"), .labelColor)
        let lm = c.view.layoutManager!
        XCTAssertEqual(lm.boundingRect(forGlyphRange: NSRange(location: 2, length: 1), in: c.view.textContainer!).minX + c.view.textContainerOrigin.x - bars[0].minX, 10, accuracy: 1)
    }

    /// Il segno "+" compare solo con il puntatore all'altezza del titolo, e solo se manca l'icona.
    func testIconHintFollowsPointer() throws {
        let (c, _) = controller([Paragraph(.title, "Titolo"), Paragraph(.body, "a"), Paragraph(.body, "b")])
        let box = try XCTUnwrap(c.view.iconRect())
        func move(_ point: NSPoint) {
            c.view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: c.view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        func margin() throws -> Data {
            let image = try XCTUnwrap(c.view.bitmapImageRepForCachingDisplay(in: box))
            c.view.cacheDisplay(in: box, to: image)
            return try XCTUnwrap(image.tiffRepresentation)
        }
        move(NSPoint(x: 200, y: box.maxY + 60))
        let empty = try margin()
        move(NSPoint(x: 200, y: box.midY))
        XCTAssertNotEqual(try margin(), empty, "puntatore sul titolo")
        c.view.isEditable = false
        XCTAssertEqual(try margin(), empty, "nota non modificabile")
        c.view.isEditable = true
        move(NSPoint(x: 200, y: box.maxY + 60))
        XCTAssertEqual(try margin(), empty, "puntatore altrove")
    }

    /// Cambiare tema ricolora tag e link senza toccare il testo né la cronologia.
    func testThemeRecolorsEditor() {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(.body, "vedi #casa")])
        let before = c.view.document
        for theme in Theme.allCases {
            c.view.setTheme(theme)
            let tag = c.view.textStorage?.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor
            XCTAssertEqual(tag?.usingColorSpace(.sRGB), theme.textColor.usingColorSpace(.sRGB), theme.label)
            XCTAssertEqual((c.view.linkTextAttributes?[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB), theme.textColor.usingColorSpace(.sRGB))
            XCTAssertEqual(c.view.insertionPointColor.usingColorSpace(.sRGB), theme.nsColor.usingColorSpace(.sRGB))
        }
        XCTAssertEqual(c.view.document, before)
        c.view.undo(nil)
        XCTAssertEqual(c.view.document, before)
    }

    /// Valori sRGB misurati sul tema scuro: testo a tinta piena e fondo al 15% su una pagina 30/30/30.
    func testHighlightColorsMatchReference() throws {
        let expected: [(Highlight, [Double], [Double])] = [
            (.purple, [219, 51, 242], [59, 35, 61]), (.pink, [255, 55, 95], [65, 36, 40]), (.orange, [255, 146, 48], [64, 47, 34]),
            (.mint, [0, 218, 195], [35, 59, 55]), (.blue, [0, 145, 255], [32, 47, 63]),
        ]
        try XCTUnwrap(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance {
            for (highlight, text, fill) in expected {
                func rgb(_ c: NSColor) -> [Double] {
                    guard let s = c.usingColorSpace(.sRGB) else { return [] }
                    return [s.redComponent, s.greenComponent, s.blueComponent].map { Double($0) * 255 }
                }
                let alpha = Double(highlight.color.alphaComponent)
                for i in 0..<3 {
                    XCTAssertEqual(rgb(highlight.textColor)[i], text[i], accuracy: 3, "\(highlight) testo")
                    // La cattura passa da Display P3: sul fondo si accetta qualche unità di scarto.
                    XCTAssertEqual(30 + (rgb(highlight.color)[i] - 30) * alpha, fill[i], accuracy: 10, "\(highlight) fondo")
                }
            }
        }
    }

    func testTagFilterCombines() {
        let lib = Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let a = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "A #uno #due")]))
        let b = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "B #uno")]))
        lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "C")]))
        let nav = Navigator(library: lib)
        nav.toggleTag("uno")
        XCTAssertEqual(Set(nav.visible.map(\.id)), [a, b])
        nav.toggleTag("due")
        XCTAssertEqual(nav.visible.map(\.id), [a])
        nav.anyTag = true
        XCTAssertEqual(Set(nav.visible.map(\.id)), [a, b])
        nav.place = .tags([])
        XCTAssertEqual(nav.visible.count, 2)
        nav.toggleTag("uno"); nav.toggleTag("uno")
        XCTAssertEqual(nav.place, .all)
        var filter = SmartFilter(.tags, .allSelected); filter.draft = "#Uno, #due"; filter.commitDraft()
        let rule = SmartRule([filter])
        XCTAssertEqual(lib.notes.filter { rule.matches($0) }.map(\.id), [a])
    }

    func testOldSmartFoldersConvert() throws {
        let old = #"{"tag":" Casa","onlyAttachments":false,"onlyPinned":true,"onlyChecklists":true,"editedWithinDays":30}"#
        let rule = try JSONDecoder().decode(SmartRule.self, from: Data(old.utf8))
        XCTAssertEqual(rule, SmartRule([SmartFilter(.tags, .allSelected, tags: ["casa"]), SmartFilter(.checklists), SmartFilter(.pinned), SmartFilter(.edited, .last30Days)]))
        XCTAssertEqual(try JSONDecoder().decode(SmartRule.self, from: JSONEncoder().encode(rule)), rule)
    }

    func testSmartFilters() {
        var done = Paragraph(.check, "x"); done.block.checked = true
        let note = Note(folder: UUID(), pinned: true, document: NoteDocument(paragraphs: [Paragraph(.title, "A #uno"), done, Paragraph(runs: [Run(text: "", file: "a.m4a")])]))
        func test(_ kind: SmartFilter.Kind, _ yes: [SmartFilter.Option], tags: [String] = [], folder: UUID? = nil) {
            for option in kind.options {
                var filter = SmartFilter(kind, option, tags: tags); filter.folder = folder
                XCTAssertEqual(filter.matches(note, now: .now), yes.contains(option), "\(kind) \(option)")
            }
        }
        test(.tags, [.anyTag, .anySelected], tags: ["uno", "due"])
        test(.created, [.today, .last24Hours, .last7Days, .last30Days])
        test(.checklists, [.anyChecklist, .completed])
        test(.attachments, [.anyFile, .audio])
        test(.folders, [.inFolder], folder: note.folder)
        test(.pinned, [.include])
        test(.locked, [.exclude])
        let filters = [SmartFilter(.pinned), SmartFilter(.locked)]
        XCTAssertFalse(SmartRule(any: false, filters).matches(note))
        XCTAssertTrue(SmartRule(any: true, filters).matches(note))
        XCTAssertFalse(SmartRule([SmartFilter(.tags, .allSelected)]).isComplete)
        XCTAssertFalse(SmartRule([SmartFilter(.folders)]).isComplete)
    }

    func testRenameFile() throws {
        let lib = Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "A")]))
        let file = try XCTUnwrap(lib.addFile(Data("x".utf8), named: "vecchio.txt", to: id))
        var doc = lib.note(id)!.document
        doc.paragraphs.append(Paragraph(runs: [Run(text: "", file: file)]))
        lib.setDocument(doc, for: id)
        lib.renameFile(file, to: "nuovo/nome", in: id)
        XCTAssertEqual(lib.note(id)?.document.files, ["nuovo-nome.txt"])
        XCTAssertEqual(lib.fileData("nuovo-nome.txt", in: id), Data("x".utf8))
        XCTAssertNil(lib.fileData(file, in: id))
    }

    func testCopyStyle() async {
        var red = Run(text: "uno"); red.style.bold = true; red.style.highlight = .pink
        let source = [Paragraph(.title, "T"), Paragraph(block: Block(kind: .heading), runs: [red]), Paragraph(.body, "due")]
        let (c, _) = controller(source)
        c.view.setSelectedRange(NSRange(location: 2, length: 3)); c.view.copyStyle()
        c.view.setSelectedRange(NSRange(location: 6, length: 3)); c.view.pasteStyle(); await spin()
        XCTAssertEqual(c.view.document.paragraphs[2].block.kind, .heading)
        XCTAssertEqual(c.view.document.paragraphs[2].runs.first?.style, red.style)
        await undo()
        XCTAssertEqual(c.view.document.paragraphs, source)
    }

    /// Rettangolo di ogni cella, nell'ordine in cui compaiono.
    private func cellRects(_ view: NoteTextView) -> [(cell: Block.Cell, rect: NSRect)] {
        guard let lm = view.layoutManager, let text = view.textStorage else { return [] }
        lm.ensureLayout(for: view.textContainer!)
        var out: [(cell: Block.Cell, rect: NSRect)] = []
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            guard let b = (value as? NSParagraphStyle)?.textBlocks.first, let cell = (text.attribute(.block, at: r.location, effectiveRange: nil) as? Block)?.cell else { return }
            let rect = lm.boundsRect(for: b, glyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)).offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            if out.last?.cell == cell { out[out.count - 1].rect = out[out.count - 1].rect.union(rect) } else { out.append((cell, rect)) }
        }
        return out
    }

    private func click(_ view: NoteTextView, _ point: NSPoint) {
        let place = view.convert(point, to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        view.mouseDown(with: event(.leftMouseDown))
    }

    func testClickAnywhereInCell() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(block: Block())])
        c.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertTable(rows: 3, columns: 2); await spin()
        func check(_ note: String) {
            let cells = cellRects(c.view)
            XCTAssertEqual(cells.count, 6)
            for (cell, rect) in cells {
                for (x, y) in [(0.5, 0.5), (0.95, 0.9), (0.03, 0.1), (0.95, 0.1), (0.5, 0.9)] {
                    c.view.setSelectedRange(NSRange(location: 0, length: 0))
                    click(c.view, NSPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y))
                    XCTAssertEqual(c.view.currentBlock.cell, cell, "\(note) riga \(cell.row) colonna \(cell.column) punto \(x) \(y)")
                }
            }
        }
        check("vuota")
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertText("testo lungo", replacementRange: NSRange(location: NSNotFound, length: 0)); await spin()
        check("con testo")
        let first = cellRects(c.view)[0].rect
        click(c.view, NSPoint(x: first.maxX - 6, y: first.midY))
        XCTAssertEqual(c.view.selectedRange(), NSRange(location: 13, length: 0), "a destra del testo si va in fondo")
    }

    private func pressReturn(_ view: NoteTextView, _ flags: NSEvent.ModifierFlags = []) {
        window.makeFirstResponder(view)
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    }

    func testReturnMovesDownInTable() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(block: Block())])
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertTable(rows: 2, columns: 2); await spin()
        c.view.insertTab(nil)
        let before = c.view.document
        pressReturn(c.view); await spin()
        XCTAssertEqual(c.view.document, before, "la riga sotto esiste già")
        XCTAssertEqual([c.view.currentBlock.cell?.row, c.view.currentBlock.cell?.column], [1, 1])
        // Dall'ultima riga ne nasce una nuova, nella stessa colonna.
        pressReturn(c.view); await spin()
        XCTAssertEqual([c.view.currentBlock.cell?.row, c.view.currentBlock.cell?.column], [2, 1])
        XCTAssertEqual(c.view.document.paragraphs.filter { $0.block.cell != nil }.count, 6)
        await undo()
        XCTAssertEqual(c.view.document, before)
        pressReturn(c.view, .shift); await spin()
        XCTAssertEqual(c.view.document.paragraphs.filter { $0.block.cell?.row == 1 && $0.block.cell?.column == 1 }.count, 2)
    }

    /// Andare a capo in una cella non deve disegnare celle nuove.
    func testEnterInsideCell() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(block: Block())])
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertTable(rows: 1, columns: 2); await spin()
        for s in ["a", "\n", "b", "\n", "c"] {
            if s == "\n" { pressReturn(c.view, .shift) } else { c.view.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            await spin(0.001)
        }
        func blocks(_ text: NSAttributedString) -> Set<ObjectIdentifier> {
            var out: Set<ObjectIdentifier> = []
            text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                for b in (value as? NSParagraphStyle)?.textBlocks ?? [] { out.insert(ObjectIdentifier(b)) }
            }
            return out
        }
        XCTAssertEqual(c.view.string, "T\na\nb\nc\n\n")
        XCTAssertEqual(blocks(c.view.textStorage!).count, 2)
        let copy = NoteTextView.make()
        copy.load(c.view.document)
        XCTAssertEqual(blocks(copy.textStorage!).count, 2)
    }

    func testTwoTablesStaySeparate() async {
        let (c, _) = controller([Paragraph(.title, "T"), Paragraph(block: Block())])
        c.view.setSelectedRange(NSRange(location: 2, length: 0))
        c.view.insertTable()
        c.view.setSelectedRange(NSRange(location: c.view.string.utf16.count, length: 0))
        c.view.insertTable()
        let p = c.view.document.paragraphs
        for (a, b) in zip(p, p.dropFirst()) {
            if let x = a.block.cell, let y = b.block.cell { XCTAssertEqual(x.table, y.table) }
        }
    }
}
