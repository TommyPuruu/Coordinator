import Foundation

/// Icone che si possono assegnare a una nota: simboli SF Symbols, divisi per argomento.
/// Per aggiungerne una basta una riga qui: nome del caso, simbolo ed etichetta. Il simbolo viene salvato nella nota.
enum NoteIcon: String, CaseIterable, Sendable {
    case star, heart, flag, bookmark, pin, bell, tag, warning = "exclamationmark.triangle"
    case empty = "circle", dashed = "circle.dashed", half = "circle.lefthalf.filled", done = "checkmark.circle.fill", pause = "pause.circle", hourglass, eye, cancelled = "xmark.circle"
    case note = "note.text", document = "doc.text", list = "list.bullet", checklist, pencil, quote = "text.quote", book, paperclip
    case lightbulb, sparkles, brain, target, puzzle = "puzzlepiece", palette = "paintpalette", map, growth = "chart.line.uptrend.xyaxis"
    case briefcase, folder, envelope, phone, calendar, clock, people = "person.2", chart = "chart.bar"
    case math = "x.squareroot", function, graph = "chart.xyaxis.line", sum, percent, operations = "plus.forwardslash.minus", ruler, solid = "cube"
    case graduationcap, books = "books.vertical", atom, lab = "testtube.2", globe, history = "building.columns", languages = "character.book.closed", theater = "theatermasks"
    case tools = "wrench.and.screwdriver", hammer, gear = "gearshape", key, scissors, computer = "desktopcomputer", code = "chevron.left.forwardslash.chevron.right", printer
    case house, cart, creditcard, euro = "eurosign.circle", gift, food = "fork.knife", health = "cross.case", pet = "pawprint"
    case airplane, car, run = "figure.run", camera, music = "music.note", game = "gamecontroller", film, leaf

    enum Group: String, CaseIterable, Sendable {
        case general = "Generali"
        case progress = "Avanzamento"
        case notes = "Appunti"
        case ideas = "Idee e progetti"
        case office = "Ufficio"
        case mathematics = "Matematica"
        case study = "Studio e scienza"
        case tools = "Strumenti"
        case home = "Casa e soldi"
        case leisure = "Tempo libero"

        var icons: [NoteIcon] {
            switch self {
            case .general: [.star, .heart, .flag, .bookmark, .pin, .bell, .tag, .warning]
            case .progress: [.empty, .dashed, .half, .done, .pause, .hourglass, .eye, .cancelled]
            case .notes: [.note, .document, .list, .checklist, .pencil, .quote, .book, .paperclip]
            case .ideas: [.lightbulb, .sparkles, .brain, .target, .puzzle, .palette, .map, .growth]
            case .office: [.briefcase, .folder, .envelope, .phone, .calendar, .clock, .people, .chart]
            case .mathematics: [.math, .function, .graph, .sum, .percent, .operations, .ruler, .solid]
            case .study: [.graduationcap, .books, .atom, .lab, .globe, .history, .languages, .theater]
            case .tools: [.tools, .hammer, .gear, .key, .scissors, .computer, .code, .printer]
            case .home: [.house, .cart, .creditcard, .euro, .gift, .food, .health, .pet]
            case .leisure: [.airplane, .car, .run, .camera, .music, .game, .film, .leaf]
            }
        }
    }

    /// Simbolo da mostrare. Il valore salvato nella nota non cambia, così le icone già scelte restano valide.
    var symbol: String {
        if self == .graph, #available(macOS 26, *) { return "graph.2d" }
        return rawValue
    }

    var label: String {
        switch self {
        case .star: "Stella"
        case .heart: "Cuore"
        case .flag: "Bandierina"
        case .bookmark: "Segnalibro"
        case .pin: "Promemoria"
        case .bell: "Avviso"
        case .tag: "Etichetta"
        case .warning: "Attenzione"
        case .empty: "Da iniziare"
        case .dashed: "In programma"
        case .half: "A metà"
        case .done: "Completato"
        case .pause: "In pausa"
        case .hourglass: "In attesa"
        case .eye: "Da rivedere"
        case .cancelled: "Annullato"
        case .note: "Appunti"
        case .document: "Documento"
        case .list: "Elenco"
        case .checklist: "Cose da fare"
        case .pencil: "Scrittura"
        case .quote: "Citazione"
        case .book: "Libro"
        case .paperclip: "Allegati"
        case .lightbulb: "Idea"
        case .sparkles: "Ispirazione"
        case .brain: "Riflessione"
        case .target: "Obiettivo"
        case .puzzle: "Progetto"
        case .palette: "Creatività"
        case .map: "Piano"
        case .growth: "Crescita"
        case .briefcase: "Lavoro"
        case .folder: "Pratica"
        case .envelope: "Posta"
        case .phone: "Telefonata"
        case .calendar: "Calendario"
        case .clock: "Orologio"
        case .people: "Persone"
        case .chart: "Dati"
        case .graduationcap: "Studio"
        case .math: "Matematica"
        case .function: "Formule"
        case .graph: "Grafico"
        case .sum: "Somma"
        case .percent: "Percentuali"
        case .operations: "Calcoli"
        case .solid: "Solidi"
        case .books: "Biblioteca"
        case .history: "Storia"
        case .theater: "Teatro"
        case .ruler: "Geometria"
        case .atom: "Scienze"
        case .lab: "Laboratorio"
        case .globe: "Geografia"
        case .languages: "Lingue"
        case .tools: "Strumenti"
        case .hammer: "Riparazioni"
        case .gear: "Configurazione"
        case .key: "Accessi"
        case .scissors: "Ritagli"
        case .computer: "Computer"
        case .code: "Codice"
        case .printer: "Stampa"
        case .house: "Casa"
        case .cart: "Spesa"
        case .creditcard: "Pagamenti"
        case .euro: "Soldi"
        case .gift: "Regali"
        case .food: "Cibo"
        case .health: "Salute"
        case .pet: "Animali"
        case .airplane: "Viaggi"
        case .car: "Auto"
        case .run: "Sport"
        case .camera: "Foto"
        case .music: "Musica"
        case .game: "Giochi"
        case .film: "Film"
        case .leaf: "Natura"
        }
    }
}
