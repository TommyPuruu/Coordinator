import SwiftUI
import XCTest
@testable import Coordinator

/// Disegna le viste della bacheca su file, per guardarle senza usare lo schermo. Solo su richiesta.
@MainActor
final class BoardSnapshots: XCTestCase {
    func testDraw() async throws {
        guard let out = ProcessInfo.processInfo.environment["COORDINATOR_SNAPSHOTS"] else { throw XCTSkip("solo su richiesta") }
        let lib = Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        var b = Board.standard
        let s = b.states.map(\.id), p = b.groups[0].tags.map(\.id), t = b.groups[1].tags.map(\.id), me = b.tag(named: "Anna", in: b.groups[2].id)!
        func day(_ n: Int) -> Date { BoardController.noon(Calendar.current.date(byAdding: .day, value: n, to: .now)!) }
        b.cards = [Board.Card("Rispondere alle email", state: s[0], tags: [p[1], t[0], me], due: day(-1)), Board.Card("Fare la spesa", state: s[0], tags: [p[2], t[2]], due: day(1)),
                   Board.Card("Ripassare il capitolo 3", state: s[0], tags: [p[1]]), Board.Card("Preparare la presentazione", state: s[1], tags: [p[0], t[0], me], due: day(1)),
                   Board.Card("Prenotare il dentista", state: s[2], tags: [p[2], t[1]], due: day(-3))]
        b.cards[0].icon = NoteIcon.envelope.rawValue; b.cards[0].notes = "Prima quelle di lavoro."
        for i in 1...5 { b.cards.append(Board.Card("Altra attività \(i)", state: s[0], due: day(1))) }
        let id = lib.addNote(document: NoteDocument(paragraphs: [Paragraph(.title, "Attività"), Paragraph(.body, "Descrizione #prova")], board: b))
        let c = BoardController(noteID: id, library: lib), nav = Navigator(library: lib)
        func draw(_ name: String, _ size: CGSize?, _ view: some View) async throws {
            for dark in [true, false] {
                let host = NSHostingView(rootView: view.environment(\.theme, .purple).tint(Theme.purple.color).environment(nav).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size ?? host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderBack(nil)
                try await Task.sleep(for: .milliseconds(400))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)-\(dark ? "scuro" : "chiaro").png"))
                window.close()
            }
        }
        let page = CGSize(width: 760, height: 600)
        try await draw("riquadro", nil, CardEditor(board: c, id: b.cards[0].id))
        try await draw("tag", nil, TagPicker(board: c, id: b.cards[0].id, group: b.groups[0].id))
        try await draw("tipi", nil, KindPanel(isPresented: .constant(true)))
        try await draw("icona", nil, IconPicker(icon: .constant(.hourglass), color: .constant(nil), tint: .constant(.orange), removeTitle: "Usa l'icona predefinita"))
        var custom = b.states[1]
        custom.id = UUID()
        custom.icon = NoteIcon.hourglass.rawValue
        try await draw("menu", nil, VStack(alignment: .leading) { ForEach(b.states + [custom]) { StateName(state: $0) }; ForEach(b.groups[1].tags) { TagName(tag: $0) } }.padding())
        try await draw("elenco", page, BoardList(board: c))
        try await draw("calendario", page, BoardCalendar(board: c))
        c.selected = b.cards[1].id
        c.renaming = s[1]
        try await draw("colonne", page, BoardColumns(board: c))
        try await draw("vuota", page, BoardList(board: BoardController(noteID: lib.addNote(document: NoteDocument(board: .standard)), library: lib)))
    }
}
