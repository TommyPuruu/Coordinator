import Foundation

/// Ricava da un'email titolo, giorno, ora e dettagli. Solo regole scritte qui sotto: niente rete e niente modelli.
enum MailReader {
    struct Found: Equatable, Sendable {
        var title: String
        /// Mezzogiorno del giorno trovato.
        var due: Date?
        /// Minuti dalla mezzanotte.
        var time: Int?
        var details: String
    }

    static func read(_ message: MailMessage, calendar: Calendar = .current) -> Found {
        let when = date(in: message.subject + "\n" + message.body, received: message.date, calendar: calendar)
        return Found(title: title(message.subject), due: when?.day, time: when?.time, details: details(message))
    }

    /// Oggetto senza "Re:", "Fwd:" ed etichette tra parentesi quadre.
    static func title(_ subject: String) -> String {
        var text = subject
        while let m = text.prefixMatch(of: #/\s*(?:(?i:re|r|i|fwd?|fw|inoltro|oggetto)\s*:|\[[^\]]{1,40}\])\s*/#), !m.0.isEmpty { text.removeSubrange(m.range) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Email senza oggetto" : text
    }

    // MARK: Data e ora

    private static let months = ["gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic"]
    private static let english = ["jan": 1, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "dec": 12]
    private static func month(_ name: Substring) -> Int? {
        let key = String(name.lowercased().prefix(3))
        return months.firstIndex(of: key).map { $0 + 1 } ?? english[key]
    }

    /// Il giorno più probabile tra quelli scritti nel testo: conta ciò che c'è scritto accanto, e i giorni già passati non valgono.
    static func date(in source: String, received: Date, calendar: Calendar = .current) -> (day: Date, time: Int?)? {
        let text = source.replacingOccurrences(of: "\u{A0}", with: " "), today = calendar.startOfDay(for: received)
        var found: [(range: Range<String.Index>, day: Date)] = []
        func add(_ range: Range<String.Index>, _ d: Int, _ m: Int, _ year: Substring?) {
            var y = year.flatMap { Int($0) } ?? calendar.component(.year, from: received)
            if y < 100 { y += 2000 }
            guard (1...31).contains(d), (1...12).contains(m), (2000...2100).contains(y), var day = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)), calendar.component(.day, from: day) == d else { return }
            // Senza anno, un giorno già passato è dell'anno prossimo solo se manca da molto.
            if year == nil, day < today.addingTimeInterval(-60 * 86_400), let next = calendar.date(byAdding: .year, value: 1, to: day) { day = next }
            guard !found.contains(where: { $0.range.overlaps(range) }) else { return }
            found.append((range, day))
        }
        for m in text.matches(of: #/\b(\d{4})-(\d{2})-(\d{2})\b/#) { add(m.range, Int(m.3)!, Int(m.2)!, m.1) }
        for m in text.matches(of: #/\b(\d{1,2})[\/.\-](\d{1,2})[\/.\-](\d{4}|\d{2})(?![\d\/])/#) { add(m.range, Int(m.1)!, Int(m.2)!, m.3) }
        for m in text.matches(of: #/(?i)\b(\d{1,2})(?:°|º|st|nd|rd|th)?\s+(?:di\s+|of\s+)?(gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre|january|february|march|april|may|june|july|august|september|october|november|december|gen|feb|mar|apr|mag|giu|lug|ago|set|sett|ott|nov|dic)\b\.?(?:,?\s+(\d{4}))?/#) {
            if let n = month(m.2) { add(m.range, Int(m.1)!, n, m.3) }
        }
        for m in text.matches(of: #/(?i)\b(january|february|march|april|may|june|july|august|september|october|november|december)\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4}))?/#) {
            if let n = month(m.1) { add(m.range, Int(m.2)!, n, m.3) }
        }
        for m in text.matches(of: #/(?i)\b(oggi|domani|dopodomani|today|tomorrow)\b/#) {
            let days = ["oggi": 0, "today": 0, "domani": 1, "tomorrow": 1, "dopodomani": 2][m.1.lowercased()] ?? 0
            if let day = calendar.date(byAdding: .day, value: days, to: today.addingTimeInterval(43_200)), !found.contains(where: { $0.range.overlaps(m.range) }) { found.append((m.range, day)) }
        }
        // Altri modi di scrivere una data ("giovedì prossimo") li riconosce macOS, che però conta da adesso.
        if found.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                // Un orario da solo ("alle 9") non è un giorno.
                if let date = m.date, let range = Range(m.range, in: text), text[range].contains(#/\p{L}{3}/#), !text[range].contains(#/^(?i:alle|ore|dalle)/#) { found.append((range, calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date)) }
            }
        }
        func score(_ item: (range: Range<String.Index>, day: Date)) -> Int {
            let start = text.index(item.range.lowerBound, offsetBy: -70, limitedBy: text.startIndex) ?? text.startIndex
            // Conta la frase che precede, non quella prima.
            let before = text[start..<item.range.lowerBound].split(omittingEmptySubsequences: false, whereSeparator: { "\n;".contains($0) }).last.map(String.init) ?? ""
            var points = time(after: item.range, in: text) == nil ? 0 : 2
            if before.contains(#/(?i)esame|appello|prova|si terr|si svolger|appuntamento|scadenza|scade|entro|convoca|incontro|riunione|colloquio|\bdata\b|giorno|exam|due|deadline|meeting/#) { points += 3 }
            if before.contains(#/(?i)effettuat|registrat|inviat|pubblicat|emess|iscrizion|prenotazioni (?:aperte|dal)|aperte|a partire|ha scritto|sent|aggiornat/#) { points -= 4 }
            if calendar.isDate(item.day, inSameDayAs: received) { points -= 1 }
            return points
        }
        let future = found.filter { $0.day >= today }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        // A parità di punti vale la prima scritta.
        guard var best = future.first else { return nil }
        for item in future where score(item) > score(best) { best = item }
        return (best.day, time(after: best.range, in: text))
    }

    /// L'ora scritta subito dopo il giorno, sulla stessa riga o in quella sotto.
    private static func time(after range: Range<String.Index>, in text: String) -> Int? {
        let end = text.index(range.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
        let near = text[range.upperBound..<end].split(separator: "\n", omittingEmptySubsequences: true).prefix(2).joined(separator: "\n")
        func minutes(_ h: Substring, _ m: Substring?) -> Int? {
            guard let h = Int(h), let m = Int(m ?? "0"), h < 24, m < 60 else { return nil }
            return h * 60 + m
        }
        // Un'altra data più avanti non va scambiata per un'ora.
        if let m = near.firstMatch(of: #/(?i)\b(?:ore|alle|dalle|h|at|ora|orario|time)\b\.?\s*:?\s*(?:ore\s*)?(\d{1,2})(?:[:.,](\d{2}))?(?![\d\/])/#) { return minutes(m.1, m.2) }
        if let m = near.firstMatch(of: #/\b(\d{1,2}):(\d{2})(?![\d\/])/#) { return minutes(m.1, m.2) }
        return nil
    }

    // MARK: Dettagli

    /// Le righe "Aula: 3B" e simili. Se non ce ne sono, le prime righe del messaggio.
    static func details(_ message: MailMessage) -> String {
        let lines = message.body.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix(">") }
        var out: [String] = []
        for line in lines {
            guard let m = line.wholeMatch(of: #/([\p{L}][\p{L}\p{N} '’\/.]{1,30}?)\s*:\s+(\S.*)/#), !["da", "a", "from", "to", "cc", "oggetto", "subject", "inviato", "sent"].contains(m.1.lowercased()) else { continue }
            out.append("\(m.1): \(m.2.prefix(160))")
            if out.count == 10 { break }
        }
        if out.isEmpty {
            var length = 0
            for line in lines where line.wholeMatch(of: #/(?i)(?:gentil|car|buongiorn|buonaser|salve|ciao|dear|hello|hi\b|egregi|spett).{0,60}/#) == nil {
                out.append(String(line.prefix(400)))
                length += line.count
                if length > 300 { break }
            }
        }
        return (["Da " + message.sender] + out).joined(separator: "\n")
    }
}
