import SwiftUI

struct DialogView: View {
    @Environment(\.dismiss) private var dismiss
    let dialog: Dialog
    let navigator: Navigator

    @State private var name: String
    @State private var rule: SmartRule
    @State private var isSmart: Bool
    @FocusState private var naming: Bool
    @State private var password = ""
    @State private var again = ""
    @State private var error = ""

    init(dialog: Dialog, navigator: Navigator) {
        self.dialog = dialog
        self.navigator = navigator
        var name = "", rule = SmartRule(), smart = false
        switch dialog {
        case .newFolder(let parent):
            name = "Nuova cartella"
            // Partendo da un filtro per tag, la cartella smart può riprenderlo.
            if parent == nil, let tags = navigator.selectedTags {
                name = tags.isEmpty ? "Tutti i tag" : navigator.placeTitle
                if !tags.isEmpty { rule = SmartRule([SmartFilter(.tags, navigator.anyTag && tags.count > 1 ? .anySelected : .allSelected, tags: tags.sorted())]) }
            }
        case .newSmart: name = "Nuova cartella smart"; smart = true
        case .edit(let folder): name = folder.name; rule = folder.rule ?? rule; smart = folder.rule != nil
        case .renameFile(let file, _): name = (file as NSString).deletingPathExtension
        default: break
        }
        _name = State(initialValue: name)
        _rule = State(initialValue: rule)
        _isSmart = State(initialValue: smart)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            content
            if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.red) }
            if !isSmart { Divider() }
            HStack {
                Spacer()
                Button(role: .cancel) { dismiss() } label: { Text("Annulla").frame(minWidth: 56) }.keyboardShortcut(.cancelAction).tint(nil)
                Button(role: destructive ? .destructive : nil) { confirm() } label: { Text(action).frame(minWidth: 56) }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }
        .padding(20).frame(width: isSmart ? 680 : 400)
        .onAppear { naming = true }
    }

    private var nameField: some View {
        HStack {
            Text("Nome:")
            TextField("Nome", text: $name).labelsHidden().focused($naming)
        }
    }

    @ViewBuilder private var content: some View {
        switch dialog {
        case .newFolder, .newSmart, .edit:
            nameField
            if canBeSmart {
                Toggle(isOn: $isSmart) {
                    Text("Trasforma in cartella smart")
                    Text("Organizza usando tag e altri filtri.")
                }.toggleStyle(.checkbox)
            }
            if isSmart { SmartFilters(rule: $rule, tags: navigator.tags, folders: navigator.library.folders.filter { $0.rule == nil }) }
        case .renameFile: nameField
        case .password(let create, _):
            SecureField("Password", text: $password)
            if create {
                SecureField("Ripeti la password", text: $again)
                Text("Vale per tutte le note protette. Se la dimentichi, il loro contenuto non si può recuperare.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .eraseNotes(let ids):
            Text(ids.count == 1 ? "La nota e i suoi allegati saranno cancellati dal disco." : "\(ids.count) note e i loro allegati saranno cancellati dal disco.")
        case .deleteFolder(let folder):
            Text(folder.rule == nil ? "Verranno eliminate anche le sottocartelle. Le note passano in Eliminate di recente." : "Le note che raccoglie restano dove sono.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canBeSmart: Bool { if case .newFolder(nil) = dialog { true } else { false } }

    private var title: String {
        switch dialog {
        case .newFolder(let parent): parent != nil ? "Nuova sottocartella" : isSmart ? "Nuova cartella smart" : "Nuova cartella"
        case .newSmart: "Nuova cartella smart"
        case .edit(let f): f.rule == nil ? "Rinomina cartella" : "Modifica cartella smart"
        case .password(let create, _): create ? "Password per le note protette" : "Sblocca le note protette"
        case .renameFile: "Rinomina allegato"
        case .eraseNotes: "Eliminare definitivamente?"
        case .deleteFolder(let f): "Eliminare «\(f.name)»?"
        }
    }

    private var action: String {
        switch dialog {
        case .newFolder, .newSmart, .edit, .renameFile: "OK"
        case .password(let create, _): create ? "Proteggi" : "Sblocca"
        case .eraseNotes, .deleteFolder: "Elimina"
        }
    }

    private var destructive: Bool { switch dialog { case .eraseNotes, .deleteFolder: true; default: false } }

    private var valid: Bool {
        switch dialog {
        case .newFolder, .newSmart, .edit: !name.trimmingCharacters(in: .whitespaces).isEmpty && (!isSmart || rule.isComplete)
        case .renameFile: !name.trimmingCharacters(in: .whitespaces).isEmpty
        case .password(let create, _): !password.isEmpty && (!create || password == again)
        default: true
        }
    }

    private func confirm() {
        let library = navigator.library
        let clean = name.trimmingCharacters(in: .whitespaces)
        for i in rule.filters.indices { rule.filters[i].commitDraft() }
        switch dialog {
        case .newFolder(let parent): navigator.place = .folder(library.addFolder(clean, parent: parent, rule: isSmart ? rule : nil))
        case .newSmart: navigator.place = .folder(library.addFolder(clean, rule: rule))
        case .edit(var folder):
            folder.name = clean
            if folder.rule != nil { folder.rule = rule }
            library.updateFolder(folder)
        case .renameFile(let file, let note):
            navigator.saveActive()
            library.renameFile(file, to: clean, in: note)
        case .password(let create, let note):
            if create { library.createPassword(password) }
            else if !library.unlock(password: password) { error = "Password errata."; password = ""; return }
            if let note { library.setLocked(true, for: note) }
        case .eraseNotes(let ids):
            navigator.selection = []
            ids.forEach { library.erase($0) }
        case .deleteFolder(let folder):
            if navigator.place == .folder(folder.id) || navigator.folder.map({ library.descendants(of: folder.id).contains($0.id) }) == true { navigator.place = .all }
            library.deleteFolder(folder.id)
        }
        dismiss()
    }
}
