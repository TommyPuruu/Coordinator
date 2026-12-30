import SwiftUI

/// Trascinamento di attività e colonne dentro la bacheca. Non usa quello di sistema, che dopo il rilascio
/// lascia per circa un secondo un'immagine semitrasparente e non dice sempre quando il gesto è finito.
@MainActor @Observable
final class BoardDrag {
    enum Item: Equatable { case card(UUID), state(UUID) }
    /// Dove finirà ciò che si trascina.
    enum Target: Equatable { case card(state: UUID, before: UUID?), column(UUID, after: Bool), day(Date) }

    nonisolated static let space = "bacheca"

    private(set) var item: Item?
    private(set) var target: Target?
    /// Punto del puntatore e angolo della copia che lo segue: li legge solo `BoardDragLayer`.
    fileprivate(set) var location = CGPoint.zero
    @ObservationIgnored fileprivate var grab = CGSize.zero
    @ObservationIgnored fileprivate var size = CGSize.zero
    /// Dopo Esc il gesto continua fino al rilascio, ma non deve più spostare nulla.
    @ObservationIgnored private var ignoring = false
    @ObservationIgnored private var scrolling: Task<Void, Never>?

    /// Zona della bacheca nelle coordinate della finestra.
    @ObservationIgnored var area = CGRect.zero
    @ObservationIgnored var cards: [UUID: CGRect] = [:]
    @ObservationIgnored var columns: [UUID: CGRect] = [:]
    @ObservationIgnored var days: [Date: CGRect] = [:]

    func move(_ item: Item, frame: CGRect, start: CGPoint, to location: CGPoint, in board: BoardController) {
        guard !ignoring, board.isEditable else { return }
        self.location = location
        if self.item == nil {
            grab = CGSize(width: start.x - frame.minX, height: start.y - frame.minY)
            size = frame.size
            self.item = item
            board.opened = nil
            board.choosingIcon = nil
            autoscroll(board)
        }
        update(board)
    }

    /// Senza animazioni: ciò che si è spostato va subito al suo posto.
    func end(in board: BoardController) {
        let item = item, target = target
        stop()
        ignoring = false
        switch (item, target) {
        case (.card(let id), .card(let state, let before)): board.place(id, in: state, before: before)
        case (.card(let id), .day(let day)): board.edit { $0.update(id) { $0.due = BoardController.noon(day) } }
        case (.state(let id), .column(let other, let after)): board.place(column: id, beside: other, after: after)
        default: break
        }
    }

    /// Esc: tutto resta dov'era.
    func cancel() { if item != nil { stop(); ignoring = true } }

    private func stop() {
        scrolling?.cancel()
        scrolling = nil
        item = nil
        target = nil
    }

    private func update(_ board: BoardController) {
        let new = CGRect(origin: .zero, size: area.size).contains(location) ? find(board) : nil
        if new != target { target = new }
    }

    private func find(_ board: BoardController) -> Target? {
        if board.options.layout == .calendar {
            guard case .card = item else { return nil }
            return days.first { $0.value.contains(location) }.map { .day($0.key) }
        }
        // La colonna più vicina: così vale anche lo spazio tra due colonne o oltre l'ultima.
        func distance(_ id: UUID) -> CGFloat {
            guard let frame = columns[id] else { return .infinity }
            return max(0, frame.minX - location.x, location.x - frame.maxX)
        }
        guard let state = board.board.states.map(\.id).min(by: { distance($0) < distance($1) }), let frame = columns[state] else { return nil }
        switch item {
        case .state(let id): return id == state ? nil : .column(state, after: location.x > frame.midX)
        case .card(let id):
            // Con un ordinamento attivo la posizione la decide l'ordine, non il puntatore.
            guard board.options.sort == .manual else { return .card(state: state, before: nil) }
            return .card(state: state, before: board.cards(in: state).first { $0.id != id && (cards[$0.id]?.midY ?? 0) > location.y }?.id)
        case nil: return nil
        }
    }

    /// Vicino ai bordi scorre la bacheca o la colonna sotto il puntatore.
    private func autoscroll(_ board: BoardController) {
        scrolling = Task { [weak self, weak board] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, let board, self.item != nil, !Task.isCancelled else { return }
                if self.scroll(in: board.window) { self.update(board) }
            }
        }
    }

    private func scroll(in window: NSWindow?) -> Bool {
        guard let content = window?.contentView else { return false }
        let point = CGPoint(x: area.minX + location.x, y: content.bounds.height - area.minY - location.y)
        var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point)?.enclosingScrollView, moved = false
        while let scroll = view {
            view = scroll.superview?.enclosingScrollView
            guard let document = scroll.documentView else { continue }
            let clip = scroll.contentView, p = scroll.convert(point, from: nil), size = scroll.bounds.size, flipped = scroll.isFlipped
            func speed(_ v: CGFloat, _ length: CGFloat) -> CGFloat { v < 36 ? -(36 - max(0, v)) / 3 : v > length - 36 ? (36 - max(0, length - v)) / 3 : 0 }
            var origin = clip.bounds.origin
            origin.x = min(max(0, origin.x + speed(p.x, size.width)), max(0, document.frame.width - clip.bounds.width))
            origin.y = min(max(0, origin.y + speed(flipped ? p.y : size.height - p.y, size.height)), max(0, document.frame.height - clip.bounds.height))
            // Un'attività non deve far scorrere in verticale la bacheca né viceversa: conta solo l'asse che ha contenuto nascosto.
            if document.frame.width <= clip.bounds.width { origin.x = clip.bounds.origin.x }
            if document.frame.height <= clip.bounds.height { origin.y = clip.bounds.origin.y }
            guard origin != clip.bounds.origin else { continue }
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
            moved = true
        }
        return moved
    }
}

/// Rende trascinabile un'attività o il titolo di una colonna.
private struct BoardDraggable: ViewModifier {
    let board: BoardController
    let item: BoardDrag.Item
    @State private var frame = CGRect.zero
    @GestureState private var active = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BoardDrag.space)) } action: { frame = $0 }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardDrag.space))
                    .updating($active) { _, active, _ in active = true }
                    .onChanged { board.drag.move(item, frame: frame, start: $0.startLocation, to: $0.location, in: board) }
                    .onEnded { _ in board.drag.end(in: board) }
            )
            // Se il sistema interrompe il gesto, `onEnded` non arriva: senza questo la bacheca resterebbe bloccata.
            .onChange(of: active) { if !active { board.drag.cancel(); board.drag.end(in: board) } }
            .onDisappear { if board.drag.item == item { board.drag.cancel(); board.drag.end(in: board) } }
    }
}

/// La copia che segue il puntatore.
private struct BoardDragLayer: View {
    let board: BoardController
    let drag: BoardDrag

    var body: some View {
        if let item = drag.item {
            face(item)
                .frame(width: drag.size.width)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .offset(x: drag.location.x - drag.grab.width, y: drag.location.y - drag.grab.height)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func face(_ item: BoardDrag.Item) -> some View {
        switch item {
        case .card(let id):
            if let card = board.board.card(id) {
                Group { if board.options.layout == .calendar { CalendarCardFace(board: board, card: card) } else { CardFace(board: board, card: card) } }
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: board.options.layout == .calendar ? 5 : 10))
            }
        case .state(let id):
            if let state = board.board.state(id) {
                HStack(spacing: 6) {
                    Image(systemName: state.symbol).foregroundStyle(state.tint.color).font(.system(size: 13, weight: .semibold)).frame(minWidth: 16)
                    Text(state.name).font(.headline).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5).padding(.horizontal, 8)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                .padding(.horizontal, -8)
            }
        }
    }
}

extension View {
    func boardDraggable(_ board: BoardController, _ item: BoardDrag.Item) -> some View { modifier(BoardDraggable(board: board, item: item)) }

    /// Zona in cui si trascina: va applicata fuori dalle viste che scorrono.
    func boardDragArea(_ board: BoardController) -> some View {
        overlay(alignment: .topLeading) { BoardDragLayer(board: board, drag: board.drag) }
            .coordinateSpace(.named(BoardDrag.space))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { board.drag.area = $0 }
    }
}
