import AppKit

/// Un'email letta da Mail. Il testo arriva solo quando serve.
struct MailMessage: Equatable, Sendable {
    /// Identificativo universale del messaggio, uguale su ogni computer.
    var id: String
    var subject: String
    var sender: String
    var date: Date
    var body = ""
    /// Dove Mail la tiene: casella e numero interno.
    var box = 0
    var number = 0

    var link: Link { .mail(id, subject: subject) }
}

/// Chiede le email all'app Mail di questo Mac. Coordinator non conosce password né server: vede ciò che vede Mail.
enum MailBridge {
    struct Failure: LocalizedError { var errorDescription: String? }

    /// Caratteri che separano campi e righe: nelle email non compaiono.
    static let field = "\u{1F}", row = "\u{1E}"
    private static let prologue = "set f to character id 31\nset r to character id 30\nset now to current date\nset out to \"\"\nwith timeout of 90 seconds\ntell application id \"com.apple.mail\"\n"
    private static let epilogue = "\nend tell\nend timeout\nreturn out"

    static let selectionScript = prologue + """
    repeat with m in (get selection)
        set out to out & (message id of m) & f & (now - (date received of m)) & f & (sender of m) & f & (subject of m) & r
    end repeat
    """ + epilogue

    /// Le ultime email di ogni casella in entrata, di tutti gli indirizzi aggiunti a Mail.
    static func recentScript(_ limit: Int) -> String {
        prologue + """
        set boxes to mailboxes of inbox
        if boxes is {} then set boxes to {inbox}
        repeat with i from 1 to count of boxes
            set b to item i of boxes
            set n to count of messages of b
            if n > \(limit) then set n to \(limit)
            if n > 0 then
                set {ns, ids, ds, ss, js} to {id, message id, date received, sender, subject} of messages 1 thru n of b
                repeat with k from 1 to n
                    set out to out & (item k of ids) & f & (now - (item k of ds)) & f & (item k of ss) & f & (item k of js) & f & i & f & (item k of ns) & r
                end repeat
            end if
        end repeat
        """ + epilogue
    }

    static func bodyScript(_ message: MailMessage) -> String {
        prologue + """
        set boxes to mailboxes of inbox
        if boxes is {} then set boxes to {inbox}
        set b to item \(message.box) of boxes
        set out to content of (first message of b whose id is \(message.number))
        """ + epilogue
    }

    static func parse(_ output: String, now: Date = .now) -> [MailMessage] {
        output.components(separatedBy: row).compactMap { line in
            let parts = line.components(separatedBy: field)
            guard parts.count >= 4, !parts[0].isEmpty else { return nil }
            // I secondi sopra 536 milioni AppleScript li scrive come 1.0E+9, con la virgola se il Mac è in italiano.
            let ago = Double(parts[1].replacingOccurrences(of: ",", with: ".")) ?? 0
            return MailMessage(id: parts[0].trimmingCharacters(in: .whitespacesAndNewlines), subject: parts[3].trimmingCharacters(in: .whitespacesAndNewlines), sender: parts[2], date: now.addingTimeInterval(-ago),
                               box: parts.count > 5 ? Int(parts[4]) ?? 0 : 0, number: parts.count > 5 ? Int(parts[5]) ?? 0 : 0)
        }
    }

    static func selection() async throws -> [MailMessage] { parse(try await run(selectionScript)) }
    static func recent(_ limit: Int = 30) async throws -> [MailMessage] { parse(try await run(recentScript(limit))) }
    static func body(_ message: MailMessage) async throws -> String { try await run(bodyScript(message)) }

    @MainActor static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty }

    /// Collega le email selezionate in Mail.
    @MainActor static func attachSelection(_ library: Library, _ use: @escaping @MainActor (Link) -> Void) {
        guard isRunning else { library.failure = "Apri Mail, seleziona un'email e riprova."; return }
        Task {
            do {
                let found = try await selection()
                if found.isEmpty { library.failure = "In Mail non c'è nessuna email selezionata." }
                found.forEach { use($0.link) }
            } catch { library.failure = error.localizedDescription }
        }
    }

    /// Lo script gira in un processo a parte: una casella lenta non blocca l'app e dopo due minuti si interrompe.
    @concurrent static func run(_ script: String) async throws -> String {
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: stop)
        defer { stop.cancel() }
        try? input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile(), problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            if problem.contains("-1743") || problem.contains("-1744") {
                throw Failure(errorDescription: "Coordinator non ha il permesso di usare Mail. Lo dai in Impostazioni di Sistema > Privacy e sicurezza > Automazione.")
            }
            throw Failure(errorDescription: "Mail non ha risposto. \(problem.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? "")")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
