import SwiftUI

/// Un mese alla volta. Trascinare un'attività su un giorno ne cambia la scadenza.
struct BoardCalendar: View {
    let board: BoardController
    @State private var month = Date.now
    private static let calendar: Calendar = {
        var c = Calendar.current
        c.locale = Locale(identifier: "it_IT")
        c.firstWeekday = 2
        return c
    }()

    /// Giorni da mostrare: settimane intere, dal lunedì che precede il primo del mese.
    static func days(of month: Date) -> [Date] {
        guard let span = calendar.dateInterval(of: .month, for: month), let last = calendar.date(byAdding: .day, value: -1, to: span.end),
              let first = calendar.dateInterval(of: .weekOfYear, for: span.start)?.start, let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end else { return [] }
        let count = calendar.dateComponents([.day], from: first, to: end).day ?? 0
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Le attività di ogni giorno: prima quelle senza ora, poi in ordine di orario.
    static func byDay(_ cards: [Board.Card]) -> [Date: [Board.Card]] {
        var out: [Date: [Board.Card]] = [:]
        for card in cards { if let due = card.due { out[calendar.startOfDay(for: due), default: []].append(card) } }
        return out.mapValues { day in
            let timed = day.filter { $0.time != nil }.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
            return day.filter { $0.time == nil } + timed
        }
    }

    var body: some View {
        let days = Self.days(of: month), cards = board.cards, byDay = Self.byDay(cards)
        let undated = cards.filter { $0.due == nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(name).font(.headline)
                Spacer()
                Button("Mese precedente", systemImage: "chevron.left") { shift(-1) }.labelStyle(.iconOnly).help("Mese precedente")
                Button("Oggi") { month = .now }
                Button("Mese successivo", systemImage: "chevron.right") { shift(1) }.labelStyle(.iconOnly).help("Mese successivo")
            }.controlSize(.small).tint(nil)
            HStack(spacing: 0) {
                ForEach(["lun", "mar", "mer", "gio", "ven", "sab", "dom"], id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
            }.accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(0..<(days.count / 7), id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { day in
                            DayCell(board: board, day: day, cards: byDay[Self.calendar.startOfDay(for: day)] ?? [], inMonth: Self.calendar.isDate(day, equalTo: month, toGranularity: .month))
                                .overlay(alignment: .leading) { if day != days[week * 7] { Rectangle().fill(.separator).frame(width: 1) } }
                        }
                    }.overlay(alignment: .top) { if week > 0 { Divider() } }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
            .clipShape(.rect(cornerRadius: 8))
            if let draft = board.draft, draft.due == nil { DraftCard(board: board) }
            if !undated.isEmpty {
                Text("Senza scadenza").font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal) { HStack(spacing: 6) { ForEach(undated) { CalendarCard(board: board, card: $0).frame(maxWidth: 180) } } }.scrollIndicators(.never)
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 20)
        .boardDragArea(board)
    }

    private var name: String {
        let text = month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT")))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    private func shift(_ by: Int) { month = Self.calendar.date(byAdding: .month, value: by, to: month) ?? month }
}

private struct DayCell: View {
    let board: BoardController
    let day: Date
    let cards: [Board.Card]
    let inMonth: Bool
    @State private var showAll = false

    var body: some View {
        GeometryReader { geo in
            // Quante attività entrano, lasciando una riga per il conteggio delle altre.
            let room = max(1, Int((geo.size.height - 26) / 21)), visible = cards.count > room ? max(0, room - 1) : cards.count
            VStack(alignment: .leading, spacing: 2) {
                number
                ForEach(cards.prefix(visible)) { CalendarCard(board: board, card: $0) }
                if cards.count > visible {
                    Button("Altre \(cards.count - visible)") { showAll = true }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 4)
                        .popover(isPresented: $showAll) { VStack(alignment: .leading, spacing: 4) { ForEach(cards) { CalendarCard(board: board, card: $0, draggable: false) } }.padding(10).frame(width: 220) }
                }
                if let due = board.draft?.due, Calendar.current.isDate(due, inSameDayAs: day) { DraftCard(board: board) }
            }.padding(3).frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(minHeight: 48)
        .background(board.drag.target == .day(day) ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture(count: 2) { board.startDraft(due: BoardController.noon(day)) }
        .contextMenu { Button("Nuova attività") { board.startDraft(due: BoardController.noon(day)) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BoardDrag.space)) } action: { board.drag.days[day] = $0 }
        .onDisappear { board.drag.days[day] = nil }
        .accessibilityElement(children: .contain).accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))))
    }

    @ViewBuilder private var number: some View {
        let today = Calendar.current.isDateInToday(day)
        Text("\(Calendar.current.component(.day, from: day))").font(.system(size: 11, weight: today ? .bold : .regular)).monospacedDigit()
            .foregroundStyle(today ? AnyShapeStyle(.tint) : inMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 3).frame(height: 16)
    }
}

private struct CalendarCard: View {
    let board: BoardController
    let card: Board.Card
    var draggable = true
    var body: some View { CalendarCardFace(board: board, card: card).cardActions(board, card, draggable: draggable) }
}

/// Aspetto di un'attività nel calendario.
struct CalendarCardFace: View {
    let board: BoardController
    let card: Board.Card

    var body: some View {
        let state = board.board.state(card.state), done = state?.step == .done
        HStack(spacing: 4) {
            Image(systemName: state?.symbol ?? "circle").font(.system(size: 9)).foregroundStyle(state?.tint.color ?? .gray).accessibilityLabel(state?.name ?? "")
            if let clock = card.clock { Text(clock).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary) }
            Text(card.title.isEmpty ? "Senza titolo" : card.title).font(.system(size: 11)).lineLimit(1).foregroundStyle(done ? .secondary : .primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5).frame(height: 19)
        .background((state?.tint.color ?? .gray).opacity(0.2), in: .rect(cornerRadius: 5))
        .overlay { if board.selected == card.id { RoundedRectangle(cornerRadius: 5).strokeBorder(.tint, lineWidth: 1.5) } }
        .contentShape(.rect)
    }
}
