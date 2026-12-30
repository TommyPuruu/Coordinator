import SwiftUI

/// Elenco delle scorciatoie, dal menu Aiuto.
struct ShortcutsView: View {
    private let groups: [(String, [(String, String)])] = [
        ("Note", [("Nuova nota", "⌘N"), ("Nuova bacheca", "⌥⌘N"), ("Nuova pagina matematica", "⌃⌘N"), ("Scegli il tipo di file", "⌥ clic su Nuova nota"), ("Nuova cartella", "⇧⌘N"), ("Duplica", "⌘D"), ("Elimina", "⌘⌫"), ("Cerca nelle note", "⌥⌘F"), ("Trova nella nota", "⌘F"), ("Trova e sostituisci", "⇧⌘F"), ("Stampa", "⌘P")]),
        ("Paragrafo", [("Titolo", "⇧⌘T"), ("Intestazione", "⇧⌘H"), ("Sottointestazione", "⇧⌘J"), ("Corpo", "⇧⌘B"), ("Monospaziato", "⇧⌘M"), ("Citazione", "⌘'"), ("Rientro", "⌘[   ⌘]"), ("Linea divisoria", "⌥⌘-")]),
        ("Elenchi", [("Checklist", "⇧⌘L"), ("Segna come completato", "⇧⌘U"), ("Elenco puntato", "⇧⌘7"), ("Elenco con trattini", "⇧⌘8"), ("Elenco numerato", "⇧⌘9"), ("Sposta voce", "⌃⌘↑   ⌃⌘↓")]),
        ("Carattere", [("Grassetto", "⌘B"), ("Corsivo", "⌘I"), ("Sottolineato", "⌘U"), ("Barrato", "⇧⌘X"), ("Evidenzia", "⇧⌘E"), ("Link", "⌘K"), ("Collega un file", "⌥⌘K oppure >>")]),
        ("Inserimento", [("Tabella", "⌥⌘T"), ("Riga sotto nella tabella", "↩"), ("A capo nella cella", "⇧↩"), ("Allega file", "⇧⌘A"), ("Copia stile", "⌥⌘C"), ("Incolla stile", "⌥⌘V"), ("Incolla e adatta stile", "⌥⇧⌘V"), ("Annulla", "⌘Z"), ("Ripristina", "⇧⌘Z")]),
        ("Bacheca", [("Nuova attività", "⌘↩"), ("Apri", "↩"), ("Elimina", "⌫"), ("Cambia stato", "⌃⌘←   ⌃⌘→"), ("Sposta", "⌃⌘↑   ⌃⌘↓")]),
        ("Matematica", [("Formula", "⌥⌘M"), ("Grafico", "⌥⌘G"), ("Nuovo blocco", "↩ ↩"), ("Esci dalla parentesi", "⇥"), ("Chiudi il blocco", "esc"), ("Sposta blocco", "⌃⌘↑   ⌃⌘↓")]),
        ("Vista", [("Elenco o galleria", "⌘1   ⌘2"), ("Chiudi o apri sezione", "⌥⌘←   ⌥⌘→"), ("Tutte le sezioni", "⌥⇧⌘←   ⌥⇧⌘→"), ("Dimensione testo", "⌘+   ⌘-   ⌘0"), ("Impostazioni", "⌘,")]),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            column(0..<3)
            column(3..<8)
        }.padding(24).fixedSize()
    }

    private func column(_ range: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(range, id: \.self) { i in
                VStack(alignment: .leading, spacing: 5) {
                    Text(groups[i].0).font(.headline)
                    ForEach(groups[i].1, id: \.0) { name, keys in
                        HStack { Text(name); Spacer(minLength: 24); Text(keys).foregroundStyle(.secondary) }
                            .accessibilityElement(children: .combine)
                    }
                }
            }
        }.frame(width: 270)
    }
}
