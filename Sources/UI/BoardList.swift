import SwiftUI

/// Le attività in una tabella, con una colonna per ogni gruppo di tag.
struct BoardList: View {
    let board: BoardController

    var body: some View {
        let cards = board.cards, groups = board.board.groups
        VStack(alignment: .leading, spacing: 0) {
            if board.draft != nil { DraftCard(board: board).padding(.horizontal, 32).padding(.bottom, 10) }
            Table(cards, selection: Bindable(board).selected) {
                TableColumn("Attività") { card in
                    HStack(spacing: 7) {
                        DoneButton(board: board, card: card)
                        if let icon = card.cardIcon { NoteIconView(symbol: Note.Symbol(name: icon.symbol, label: icon.label), color: card.iconColor.flatMap { Theme(rawValue: $0) }).accessibilityHidden(true) }
                        Text(card.title.isEmpty ? "Senza titolo" : card.title).foregroundStyle(board.board.isDone(card) ? .secondary : .primary).lineLimit(1)
                        if card.review { ReviewLabel() }
                        if !card.links.isEmpty { Image(systemName: "paperclip").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityLabel("Con file collegati").help(card.links.map { ChipLook($0, in: board.library).title }.joined(separator: "\n")) }
                    }.frame(minHeight: 20).cardPopover(board, card)
                }.width(min: 150, ideal: 190)
                TableColumn("Scadenza") { card in if let due = card.due { DueLabel(due: due, late: board.board.isOverdue(card), clock: card.clock) } }.width(min: 60, ideal: 86)
                TableColumn("Stato") { card in Text(board.board.state(card.state)?.name ?? "").foregroundStyle(.secondary) }.width(min: 56, ideal: 68)
                TableColumnForEach(groups) { group in
                    TableColumn(group.name) { card in HStack(spacing: 4) { ForEach(board.board.labels(card, in: group.id)) { TagChip(tag: $0) } } }.width(min: 60, ideal: 74)
                }
            }
            .tableStyle(.inset).alternatingRowBackgrounds(.disabled).scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let card = board.board.card(ids.first) { CardMenu(board: board, card: card) } else { Button("Nuova attività") { board.startDraft() } }
            } primaryAction: { ids in board.selected = ids.first; board.opened = ids.first }
            .onDeleteCommand { if let id = board.selected { board.remove(id) } }
            .padding(.horizontal, 22)
        }
        .overlay { if cards.isEmpty, board.draft == nil { BoardEmpty(board: board) } }
    }
}

/// Segna l'attività come completata, o la riporta al primo stato.
struct DoneButton: View {
    let board: BoardController
    let card: Board.Card
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let state = board.board.state(card.state), done = state?.step == .done
        Button {
            if let next = board.board.states.first(where: { $0.step == (done ? .todo : .done) }) ?? board.board.states.first { board.edit { $0.move(card.id, to: next.id) } }
        } label: {
            Image(systemName: state?.symbol ?? "circle").foregroundStyle(prominence == .increased ? .white : state?.tint.color ?? .gray).font(.system(size: 14))
        }
        .buttonStyle(.plain).help(done ? "Segna come da fare" : "Segna come completata")
        .accessibilityLabel(done ? "Segna come da fare" : "Segna come completata")
        .disabled(!done && !board.board.states.contains { $0.step == .done })
    }
}

struct BoardEmpty: View {
    let board: BoardController
    var body: some View {
        if board.options.isFiltering || !board.search.isEmpty {
            ContentUnavailableView("Nessuna attività corrisponde", systemImage: "line.3.horizontal.decrease")
        } else {
            ContentUnavailableView { Label("Nessuna attività", systemImage: "checklist") } actions: { Button("Nuova attività") { board.startDraft() }.tint(nil) }
        }
    }
}
