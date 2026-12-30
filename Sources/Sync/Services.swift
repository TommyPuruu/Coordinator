import AppKit
import EventKit
import Observation

/// Avvia calendario, cartella condivisa ed email quando serve, e li lascia fermi quando sono spenti.
@MainActor @Observable
final class Services {
    let library: Library
    let calendar: CalendarSync
    let apple: AppleCalendar
    let folder: FolderSync
    let mail: MailRules
    /// Il permesso per Calendario non avvisa quando cambia: lo si rilegge tornando nell'app.
    private(set) var calendarAllowed = AppleCalendar.isAllowed

    @ObservationIgnored private var waiting: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0

    init(library: Library) {
        self.library = library
        apple = AppleCalendar()
        calendar = CalendarSync(library: library, store: apple)
        folder = FolderSync(library: library)
        mail = MailRules(library: library)
        apple.chosen = { [weak calendar] in calendar?.rule.calendar }
    }

    func start() {
        guard timer == nil else { return }
        library.changed = { [weak self] in self?.afterChange() }
        calendar.onRule = { [weak self] in self?.later("calendario", 0.5) { $0.calendar.run() } }
        // Un minuto con molta tolleranza: il sistema lo unisce ad altri risvegli.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let center = NotificationCenter.default
        center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.later("calendario", 1) { $0.calendar.run() } } }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.wake() } }
        wake()
    }

    private func wake() {
        if calendarAllowed != AppleCalendar.isAllowed { calendarAllowed = AppleCalendar.isAllowed }
        later("calendario", 1) { $0.calendar.run() }
        later("cartella", 1) { services in Task { await services.folder.run() } }
        later("email", 2) { services in Task { await services.mail.run() } }
    }

    private func tick() {
        ticks += 1
        // In secondo piano, o in Risparmio energetico, si controlla ogni cinque minuti.
        let quiet = !NSApp.isActive || ProcessInfo.processInfo.isLowPowerModeEnabled
        if !quiet || ticks % 5 == 0 { Task { await folder.run() } }
        if ticks % 5 == 0 { Task { await mail.run() } }
    }

    private func afterChange() {
        if calendar.rule.isOn { later("calendario", 2) { $0.calendar.run() } }
        if folder.state != nil { later("cartella", 4) { services in Task { await services.folder.run() } } }
    }

    /// Più richieste ravvicinate ne fanno una sola.
    private func later(_ key: String, _ seconds: Double, _ work: @escaping @MainActor (Services) -> Void) {
        waiting[key]?.cancel()
        waiting[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            work(self)
        }
    }

    /// Accende o spegne il calendario. Spegnendolo, gli eventi creati da Coordinator si tolgono.
    func setCalendar(_ on: Bool) async {
        guard on else { calendar.removeAll(); calendar.rule.isOn = false; return }
        guard await apple.askAccess() else { calendarAllowed = false; return }
        calendarAllowed = true
        calendar.rule.isOn = true
    }

    func chooseCalendar(_ id: String?) {
        guard id != calendar.rule.calendar else { return }
        calendar.removeAll()
        calendar.rule.calendar = id
    }

    func makeCalendar() {
        do { chooseCalendar(try apple.makeCalendar(named: "Coordinator")) }
        catch { library.failure = "Impossibile creare il calendario: \(error.localizedDescription)" }
    }
}
