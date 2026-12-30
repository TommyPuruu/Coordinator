import EventKit
import SwiftUI

/// Bacheche dell'archivio, per scegliere categorie e destinazioni.
private extension Library {
    var boards: [(note: Note, board: Board)] { notes.filter { $0.deleted == nil && !isSealed($0) }.compactMap { note in note.document.board.map { (note, $0) } }.sorted { $0.note.displayTitle.localizedStandardCompare($1.note.displayTitle) == .orderedAscending } }
}

private struct Explanation: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

struct CalendarSettings: View {
    @Environment(Services.self) private var services

    var body: some View {
        @Bindable var sync = services.calendar
        Form {
            Section {
                Toggle("Metti le scadenze nel calendario di Apple", isOn: Binding(get: { sync.rule.isOn && services.calendarAllowed }, set: { on in Task { await services.setCalendar(on) } }))
                if sync.rule.isOn, services.calendarAllowed {
                    Picker("Calendario", selection: Binding(get: { sync.rule.calendar }, set: { services.chooseCalendar($0) })) {
                        if sync.rule.calendar == nil { Text("Scegli…").tag(String?.none) }
                        ForEach(services.apple.calendars, id: \.calendarIdentifier) { Text("\($0.title) (\($0.source.title))").tag(Optional($0.calendarIdentifier)) }
                    }
                    if !services.apple.calendars.contains(where: { $0.title == "Coordinator" }) { Button("Crea un calendario «Coordinator»") { services.makeCalendar() }.tint(nil) }
                }
            } footer: {
                if !services.calendarAllowed, EKEventStore.authorizationStatus(for: .event) != .notDetermined {
                    Explanation("Coordinator non può leggere i calendari. Lo permetti in Impostazioni di Sistema > Privacy e sicurezza > Calendari.")
                } else {
                    Explanation("Titolo, giorno e ora si aggiornano da entrambe le parti. Se spegni l'opzione, gli eventi creati da Coordinator vengono tolti. Compaiono anche i calendari di Google, se l'account è aggiunto all'app Calendario.")
                }
            }
            if sync.rule.isOn, services.calendarAllowed {
                Section {
                    Picker("Includi", selection: $sync.rule.mode) { ForEach(CalendarRule.Mode.allCases, id: \.self) { Text($0.label) } }
                    if sync.rule.mode == .some { Categories(rule: $sync.rule, boards: services.library.boards) }
                } footer: {
                    Explanation(sync.rule.mode == .manual ? "Apri un'attività con una scadenza e scegli «Includi» alla voce Calendario." : "Ogni attività si può comunque includere o escludere a mano, alla voce Calendario del suo riquadro.")
                }
            }
            if let problem = sync.problem { Problem(text: problem) }
        }
        .formStyle(.grouped).scrollIndicators(.never).fixedSize(horizontal: false, vertical: true)
    }
}

/// Bacheche, stati e tag da includere, ognuno in un menu.
private struct Categories: View {
    @Binding var rule: CalendarRule
    let boards: [(note: Note, board: Board)]

    var body: some View {
        // Stati e tag delle sole bacheche scelte, se ce ne sono.
        let shown = boards.filter { rule.boards.isEmpty || rule.boards.contains($0.note.id) }
        choice("Bacheche", none: "Tutte", $rule.boards, [("", boards.map { ($0.note.id, $0.note.displayTitle) })])
        choice("Stati", none: "Tutti", $rule.states, shown.map { ($0.note.displayTitle, $0.board.states.map { ($0.id, $0.name) }) })
        choice("Tag", none: "Tutti", $rule.tags, shown.map { ($0.note.displayTitle, $0.board.groups.flatMap { $0.tags.map { ($0.id, $0.name) } }) })
        if rule.boards.isEmpty, rule.states.isEmpty, rule.tags.isEmpty { Explanation("Scegli almeno una bacheca, uno stato o un tag.") }
    }

    private func choice(_ title: String, none: String, _ set: Binding<Set<UUID>>, _ sections: [(String, [(UUID, String)])]) -> some View {
        let names = sections.flatMap(\.1).filter { set.wrappedValue.contains($0.0) }.map(\.1)
        return LabeledContent(title) {
            Menu(names.isEmpty ? none : Array(Set(names)).sorted().joined(separator: ", ")) {
                Button(none) { set.wrappedValue = [] }
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    Section(section.0) {
                        ForEach(section.1, id: \.0) { id, name in Toggle(name, isOn: Binding(get: { set.wrappedValue.contains(id) }, set: { _ in set.wrappedValue.formSymmetricDifference([id]) })) }
                    }
                }
            }.fixedSize()
        }
    }
}

struct FolderSettings: View {
    @Environment(Services.self) private var services

    var body: some View {
        let sync = services.folder
        Form {
            Section {
                if let state = sync.state {
                    LabeledContent("Cartella") { Text((state.folder as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle).textSelection(.enabled) }
                    LabeledContent("Ultimo controllo") {
                        if sync.isRunning { ProgressView().controlSize(.small) } else { Text(sync.last.map { $0.formatted(.dateTime.hour().minute().second()) } ?? "Non ancora") }
                    }
                    HStack {
                        Button("Sincronizza adesso") { Task { await sync.run() } }.disabled(sync.isRunning)
                        Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: state.folder)]) }
                        Spacer()
                        Button("Smetti di sincronizzare") { sync.stop() }
                    }.tint(nil)
                } else {
                    HStack {
                        if let drive = FolderSync.googleDrive { Button("Usa Google Drive") { sync.start(in: drive) }.buttonStyle(.borderedProminent) }
                        Button("Scegli una cartella…") { choose() }.tint(nil)
                    }
                }
            } header: { Text("Note, bacheche e pagine su più Mac") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if sync.state == nil, FolderSync.googleDrive == nil {
                        Explanation("Su questo Mac non c'è l'app Google Drive, che crea la cartella da usare. Dopo averla installata torna qui. Va bene anche una cartella di un altro servizio.")
                    }
                    Explanation("Coordinator tiene una copia dell'archivio nella cartella «\(FolderSync.folderName)» e unisce le modifiche. Se la stessa nota cambia su due Mac, resta la versione più recente e l'altra diventa una copia. Le note protette restano cifrate anche lì, le altre no.")
                }
            }
            if let problem = sync.problem { Problem(text: problem) }
        }
        .formStyle(.grouped).scrollIndicators(.never).fixedSize(horizontal: false, vertical: true)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Sincronizza qui"
        if panel.runModal() == .OK, let url = panel.url { services.folder.start(in: url) }
    }
}

struct MailSettings: View {
    @Environment(Services.self) private var services
    @State private var editing: MailRule?

    var body: some View {
        let mail = services.mail
        Form {
            Section {
                ForEach(mail.rules) { rule in
                    HStack {
                        Toggle(isOn: Binding(get: { rule.isOn }, set: { on in update(rule.id) { $0.isOn = on } })) {
                            Text(name(rule))
                            Text(services.library.note(rule.board).map { "In «\($0.displayTitle)»" } ?? "La bacheca non esiste più")
                        }.toggleStyle(.checkbox)
                        Spacer()
                        Button("Modifica") { editing = rule }.tint(nil)
                        Button("Elimina la regola", systemImage: "trash") { mail.rules.removeAll { $0.id == rule.id } }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Elimina la regola")
                    }
                }
                HStack {
                    Button("Nuova regola…") { editing = MailRule(board: services.library.boards.first?.note.id) }.disabled(services.library.boards.isEmpty)
                    Spacer()
                    if !mail.rules.isEmpty {
                        if mail.isRunning { ProgressView().controlSize(.small) }
                        Button("Controlla adesso") { Task { await mail.run() } }.disabled(mail.isRunning || !MailBridge.isRunning)
                    }
                }.tint(nil)
            } header: { Text("Email che diventano attività") } footer: {
                Explanation(services.library.boards.isEmpty ? "Crea prima una bacheca: le attività vanno lì." : "Coordinator guarda le email nuove di tutti gli indirizzi dell'app Mail, ogni cinque minuti mentre Mail è aperta. Data, ora e dettagli si ricavano su questo Mac, senza inviare nulla. Le attività arrivano con il segno «Da controllare».")
            }
            if let problem = mail.problem { Problem(text: problem) }
        }
        .formStyle(.grouped).scrollIndicators(.never).fixedSize(horizontal: false, vertical: true)
        .sheet(item: $editing) { rule in
            MailRuleEditor(rule: rule, isNew: !mail.rules.contains { $0.id == rule.id }) { new in
                if let i = mail.rules.firstIndex(where: { $0.id == new.id }) { mail.rules[i] = new } else { mail.rules.append(new) }
            }.themed()
        }
    }

    private func name(_ rule: MailRule) -> String {
        [rule.sender.isEmpty ? nil : "Da \(rule.sender)", rule.words.isEmpty ? nil : "con \(rule.words)"].compactMap(\.self).joined(separator: ", ")
    }
    private func update(_ id: UUID, _ edit: (inout MailRule) -> Void) { if let i = services.mail.rules.firstIndex(where: { $0.id == id }) { edit(&services.mail.rules[i]) } }
}

struct MailRuleEditor: View {
    @Environment(Services.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State var rule: MailRule
    let isNew: Bool
    let save: (MailRule) -> Void
    @State private var matches: [MailRules.Match]?
    @State private var isTesting = false

    var body: some View {
        let boards = services.library.boards, board = boards.first { $0.note.id == rule.board }?.board
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Mittente", text: $rule.sender, prompt: Text("universita.it, segreteria"))
                    TextField("Parole", text: $rule.words, prompt: Text("esame, prenotazione, appello"))
                    Picker("Devono comparire", selection: $rule.everyWord) { Text("Almeno una").tag(false); Text("Tutte").tag(true) }
                } header: { Text("Se arriva un'email") } footer: {
                    Explanation(rule.hasSender ? "Separa più voci con una virgola. Le parole si cercano nell'oggetto e nel testo." : "Separa più voci con una virgola. Senza un mittente, le parole si cercano solo nell'oggetto.")
                }
                Section("Aggiungi un'attività") {
                    Picker("Bacheca", selection: $rule.board) { ForEach(boards, id: \.note.id) { Text($0.note.displayTitle).tag(Optional($0.note.id)) } }
                        .onChange(of: rule.board) { rule.state = nil; rule.tags = [] }
                    if let board {
                        Picker("Stato", selection: Binding(get: { board.state(rule.state)?.id ?? board.states[0].id }, set: { rule.state = $0 })) { ForEach(board.states) { Text($0.name).tag($0.id) } }
                        LabeledContent("Tag") {
                            let chosen = board.groups.flatMap(\.tags).filter { rule.tags.contains($0.id) }
                            Menu(chosen.isEmpty ? "Nessuno" : chosen.map(\.name).joined(separator: ", ")) {
                                ForEach(board.groups) { group in
                                    Section(group.name) {
                                        ForEach(group.tags) { tag in
                                            Toggle(isOn: Binding(get: { rule.tags.contains(tag.id) }, set: { on in if on { rule.tags.append(tag.id) } else { rule.tags.removeAll { $0 == tag.id } } })) { TagName(tag: tag) }
                                        }
                                    }
                                }
                            }.fixedSize()
                        }
                    }
                }
                Section {
                    HStack {
                        Button("Prova sulle ultime email") { test() }.disabled(!rule.isComplete || isTesting).tint(nil)
                        if isTesting { ProgressView().controlSize(.small) }
                    }
                    if let problem = services.mail.problem { Problem(text: problem) }
                    else if let matches {
                        if matches.isEmpty { Explanation("Nessuna delle ultime email corrisponde.") }
                        ForEach(matches) { match in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(match.found.title).lineLimit(1)
                                    Text(match.found.due.map { "Scadenza " + DueLabel.text($0) + (match.found.time.map { String(format: ", %d:%02d", $0 / 60, $0 % 60) } ?? "") } ?? "Nessuna data trovata").font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if match.isAdded { Text("Aggiunta").foregroundStyle(.secondary) }
                                else { Button("Aggiungi") { services.mail.add(match.message, by: rule); mark(match.id) }.tint(nil) }
                            }
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction).tint(nil)
                Button(isNew ? "Crea regola" : "Salva") { save(rule); dismiss() }.keyboardShortcut(.defaultAction).disabled(!rule.isComplete)
            }.padding(16)
        }
        .frame(width: 520, height: 560)
        .onChange(of: rule) { matches = nil }
    }

    private func test() {
        isTesting = true
        Task { matches = await services.mail.test(rule); isTesting = false }
    }
    private func mark(_ id: String) { if let i = matches?.firstIndex(where: { $0.id == id }) { matches?[i].isAdded = true } }
}
