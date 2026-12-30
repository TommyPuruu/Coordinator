import AppKit
import XCTest
@testable import Coordinator

@MainActor
final class CoordinatorTests: XCTestCase {
    private func editor(_ paragraphs: [Paragraph]) -> NoteTextView {
        let v = NoteTextView.make()
        v.load(NoteDocument(paragraphs: paragraphs))
        return v
    }
    private func end(_ v: NoteTextView) { v.setSelectedRange(NSRange(location: v.string.utf16.count, length: 0)) }
    private func type(_ v: NoteTextView, _ s: String) {
        for c in s { if c == "\n" { v.insertNewline(nil) } else { v.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
    }
    private func kinds(_ v: NoteTextView) -> [Block.Kind] { v.document.paragraphs.map(\.block.kind) }
    private func tempLibrary() -> Library { Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) }

    func testRoundTrip() {
        var bold = Run(text: "grassetto"); bold.style.bold = true; bold.style.highlight = .mint
        var check = Paragraph(.check, "fatto"); check.block.checked = true; check.block.indent = 1
        let doc = NoteDocument(paragraphs: [Paragraph(.title, "Uno"), Paragraph(block: Block(), runs: [Run(text: "a "), bold]), check, Paragraph(.number, "")])
        XCTAssertEqual(editor(doc.paragraphs).document, doc)
    }

    func testTitleThenBody() {
        let v = editor([Paragraph(.title, "")])
        type(v, "Spesa\npane")
        XCTAssertEqual(v.document.paragraphs, [Paragraph(.title, "Spesa"), Paragraph(.body, "pane")])
    }

    func testChecklistTyping() {
        let v = editor([Paragraph(.title, "T"), Paragraph()])
        end(v)
        type(v, "[] uno\ndue\n\nfine")
        XCTAssertEqual(kinds(v), [.title, .check, .check, .body])
        XCTAssertEqual(v.string, "T\nuno\ndue\nfine")
    }

    func testBackspaceLeavesList() {
        let v = editor([Paragraph(.bullet, "uno")])
        v.setSelectedRange(NSRange(location: 0, length: 0))
        v.deleteBackward(nil)
        XCTAssertEqual(kinds(v), [.body])
        XCTAssertEqual(v.string, "uno")
    }

    func testBoldTypingAndUndo() {
        let v = editor([Paragraph(.body, "uno due")])
        v.setSelectedRange(NSRange(location: 0, length: 3))
        v.changeInline { $0.bold = true }
        XCTAssertTrue(v.document.paragraphs[0].runs[0].style.bold)
        v.undo(nil)
        XCTAssertEqual(v.document.paragraphs[0].runs, [Run(text: "uno due")])
    }

    func testTable() {
        let v = editor([Paragraph(.title, "T"), Paragraph()])
        end(v)
        v.insertTable(rows: 2, columns: 2)
        type(v, "a"); v.insertTab(nil); type(v, "b"); v.insertTab(nil); type(v, "c"); v.insertTab(nil); type(v, "d")
        var cells = v.document.paragraphs.filter { $0.block.cell != nil }
        XCTAssertEqual(cells.map(\.text), ["a", "b", "c", "d"])
        XCTAssertNil(v.document.paragraphs.last?.block.cell)
        v.insertTab(nil)
        XCTAssertEqual(v.currentBlock.cell?.row, 2)
        v.editTable(.deleteRow)
        v.editTable(.deleteColumn)
        cells = v.document.paragraphs.filter { $0.block.cell != nil }
        XCTAssertEqual(cells.count, 2)
        // Cancellare all'inizio di una cella non deve fondere due celle.
        let before = v.document
        let second = (v.string as NSString).range(of: "\n", options: [], range: NSRange(location: 2, length: v.string.utf16.count - 2))
        v.setSelectedRange(NSRange(location: NSMaxRange(second), length: 0))
        v.deleteBackward(nil)
        XCTAssertEqual(v.document, before)
        v.editTable(.deleteTable)
        XCTAssertFalse(v.document.paragraphs.contains { $0.block.cell != nil })
    }

    func testCopyPasteKeepsFormat() {
        let v = editor([Paragraph(.check, "uno"), Paragraph(.heading, "due"), Paragraph()])
        let board = NSPasteboard(name: .init("coordinator.test"))
        board.clearContents()
        v.setSelectedRange(NSRange(location: 0, length: 8))
        XCTAssertTrue(v.writeSelection(to: board, type: NoteTextView.fragmentType))
        end(v)
        XCTAssertTrue(v.readSelection(from: board, type: NoteTextView.fragmentType))
        XCTAssertEqual(kinds(v).prefix(4), [.check, .heading, .check, .heading])
    }

    func testPersistenceAndTrash() {
        let lib = tempLibrary()
        let folder = lib.addFolder("Lavoro")
        let id = lib.addNote(in: folder, document: NoteDocument(paragraphs: [Paragraph(.title, "Ciao"), Paragraph(.body, "testo #Idea")]))
        let again = Library(root: lib.root)
        XCTAssertEqual(again.note(id)?.title, "Ciao")
        XCTAssertEqual(again.note(id)?.document.tags, ["idea"])
        again.deleteFolder(folder)
        XCTAssertNotNil(again.note(id)?.deleted)
        again.restore([id])
        XCTAssertNil(again.note(id)?.folder)
    }

    func testLockedNoteIsEncryptedOnDisk() throws {
        let lib = tempLibrary()
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Conto"), Paragraph(.body, "segretissimo")]))
        let file = try XCTUnwrap(lib.addFile(Data("allegato".utf8), named: "a.txt", to: id))
        lib.createPassword("prova")
        lib.setLocked(true, for: id)
        Library.flush()
        let raw = try String(contentsOf: lib.root.appending(path: "Notes/\(id.uuidString).json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("segretissimo"))
        XCTAssertNotEqual(try Data(contentsOf: lib.root.appending(path: "Files/\(id.uuidString)/\(file)")), Data("allegato".utf8))
        let again = Library(root: lib.root)
        XCTAssertFalse(again.unlock(password: "sbagliata"))
        XCTAssertTrue(again.unlock(password: "prova"))
        XCTAssertEqual(again.note(id)?.document.paragraphs.last?.text, "segretissimo")
        XCTAssertEqual(again.fileData(file, in: id), Data("allegato".utf8))
        again.setLocked(false, for: id)
        XCTAssertEqual(Library(root: lib.root).note(id)?.document.paragraphs.last?.text, "segretissimo")
    }

    func testClickTogglesCheckbox() throws {
        let v = editor([Paragraph(.check, "uno"), Paragraph(.check, "due")])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(v)
        v.layoutManager?.ensureLayout(for: try XCTUnwrap(v.textContainer))
        let point = v.convert(try XCTUnwrap(v.checkboxCenter(at: 4)), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        v.mouseDown(with: click)
        XCTAssertEqual(v.document.paragraphs.map(\.block.checked), [false, true])
        v.undo(nil)
        XCTAssertEqual(v.document.paragraphs.map(\.block.checked), [false, false])
    }

    func testMenuActsOnActiveWindowNote() {
        let lib = tempLibrary()
        let a = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "A")]))
        let b = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "B")]))
        let nav = Navigator(library: lib)
        nav.selection = [a]
        nav.editor = EditorController(noteID: b, library: lib, scale: 1)
        XCTAssertEqual(nav.commandNote?.id, b)
        nav.remove(nav.commandTargets)
        XCTAssertNotNil(lib.note(b)?.deleted)
        XCTAssertNil(lib.note(a)?.deleted)
        XCTAssertEqual(nav.selection, [a])
    }

    func testMoveRowsAndColumns() {
        let v = editor([Paragraph(.title, "T"), Paragraph()])
        end(v)
        v.insertTable(rows: 2, columns: 2)
        type(v, "a"); v.insertTab(nil); type(v, "b"); v.insertTab(nil); type(v, "c"); v.insertTab(nil); type(v, "d")
        func cells() -> [String] { v.document.paragraphs.filter { $0.block.cell != nil }.map(\.text) }
        v.editTable(.moveRow(-1))
        XCTAssertEqual(cells(), ["c", "d", "a", "b"])
        v.editTable(.moveColumn(-1))
        XCTAssertEqual(cells(), ["d", "c", "b", "a"])
        v.editTable(.moveRow(-1))
        XCTAssertEqual(cells(), ["d", "c", "b", "a"])
        XCTAssertNotNil(v.tableHandles())
        v.undo(nil)
        XCTAssertNotEqual(cells(), ["d", "c", "b", "a"])
    }

    func testChecklistActions() {
        func item(_ s: String, _ checked: Bool, _ indent: Int = 0) -> Paragraph {
            var p = Paragraph(.check, s); p.block.checked = checked; p.block.indent = indent; return p
        }
        let v = editor([Paragraph(.title, "T"), item("a", true), item("a1", false, 1), item("b", false), Paragraph(.body, "fine")])
        v.editChecklist(.checkedToBottom)
        XCTAssertEqual(v.document.paragraphs.map(\.text), ["T", "b", "a", "a1", "fine"])
        v.editChecklist(.deleteChecked)
        XCTAssertEqual(v.document.paragraphs.map(\.text), ["T", "b", "a1", "fine"])
        v.editChecklist(.checkAll)
        XCTAssertEqual(v.document.paragraphs.map(\.block.checked), [false, true, true, false])
    }

    func testSearchTokensAndScope() {
        let lib = tempLibrary()
        let folder = lib.addFolder("F")
        let a = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "A"), Paragraph(.check, "x")]))
        lib.addNote(in: folder, document: NoteDocument(paragraphs: [Paragraph(.title, "B")]))
        let nav = Navigator(library: lib)
        nav.place = .folder(folder)
        nav.tokens = [.checklists]
        XCTAssertTrue(nav.visible.isEmpty)
        nav.scope = .all
        XCTAssertEqual(nav.visible.map(\.id), [a])
    }

    func testSmartFoldersAndTags() {
        let lib = tempLibrary()
        let rule = SmartRule([SmartFilter(.tags, .allSelected, tags: ["lavoro"]), SmartFilter(.checklists)])
        let smart = lib.addFolder("Smart", rule: rule)
        let hit = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "A"), Paragraph(.check, "x #lavoro")]))
        lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "B #lavoro")]))
        let nav = Navigator(library: lib)
        XCTAssertEqual(nav.tags, ["lavoro"])
        XCTAssertEqual(nav.notes(in: .tags(["lavoro"])).count, 2)
        nav.place = .folder(smart)
        XCTAssertEqual(nav.visible.map(\.id), [hit])
        XCTAssertEqual(nav.selection, [hit])
        // Tolto il tag, la nota esce da sola dalla cartella smart.
        lib.setDocument(NoteDocument(paragraphs: [Paragraph(.title, "A"), Paragraph(.check, "x")]), for: hit)
        XCTAssertTrue(nav.visible.isEmpty)
        let recent = SmartRule([SmartFilter(.edited, .last7Days)])
        var old = Note(); old.modified = .now.addingTimeInterval(-8 * 86_400)
        XCTAssertFalse(recent.matches(old))
        XCTAssertTrue(recent.matches(Note()))
    }

    func testMarkdown() {
        let source = "# Titolo\ntesto **forte**\n- [x] fatto\n- voce\n1. primo"
        XCTAssertEqual(Markdown.export(Markdown.parse(source)), source)
    }

    func testPDF() throws {
        let lib = tempLibrary()
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "PDF"), Paragraph(.check, "voce")]))
        let url = lib.root.appending(path: "x.pdf")
        XCTAssertTrue(Export.writePDF(try XCTUnwrap(lib.note(id)), lib, to: url))
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 500)
    }
}
