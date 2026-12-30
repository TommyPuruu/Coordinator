# Coordinator

<p align="center">
  <img src="docs/icon-light.png" width="180" alt="Icona di Coordinator, aspetto chiaro">
  <img src="docs/icon-dark.png" width="180" alt="Icona di Coordinator, aspetto scuro">
</p>

<p align="center">
  <a href="https://github.com/TommyPuruu/Coordinator/releases/latest/download/Coordinator.dmg"><b>Scarica Coordinator per macOS (DMG)</b></a><br>
  macOS 15 o successivo · Apple Silicon
</p>

**Coordinator** è un'app di note per Mac con tre tipi di pagina: note di testo, bacheche kanban e pagine matematiche con formule e grafici interattivi. Stanno tutte nelle stesse cartelle, con gli stessi tag e la stessa ricerca.

Chi conosce Note di Apple ritrova la stessa disposizione, gli stessi comandi e le stesse scorciatoie. Le note restano **sul tuo Mac**: niente account e niente server. È scritta in Swift 6 con SwiftUI e AppKit.

[Note](#note) · [Bacheche](#bacheche-kanban) · [Matematica](#pagine-matematiche) · [Organizzazione](#cartelle-tag-e-ricerca) · [Collegamenti](#collegamenti-tra-file) · [Calendario](#calendario) · [Email](#email) · [Privacy](#dati-e-privacy) · [Installazione](#installazione)

![Una nota con checklist, tabella, evidenziatore e codice colorato](docs/nota.png)

## Note

- **Stili:** titolo, intestazioni, corpo, monospaziato e citazione; grassetto, corsivo, sottolineato, barrato e cinque colori di evidenziatore.
- **Elenchi:** checklist, elenchi puntati, con trattini e numerati, su più livelli. Le voci completate si possono spostare in fondo o eliminare tutte insieme.
- **Tabelle:** Invio scende di una riga e, se serve, la crea; ⇧ Invio va a capo dentro la cella.
- **Codice colorato** in 21 linguaggi, tra cui Swift, Python, JavaScript, C++, Java, SQL e LaTeX. Il linguaggio si sceglie dal blocco.
- **Sezioni richiudibili** sotto le intestazioni.
- **Allegati:** foto, video, documenti e registrazioni audio fatte dall'app.
- **Icone:** 80 simboli da mettere accanto al titolo, ognuno nel colore che preferisci.

![La stessa nota con l'aspetto scuro](docs/nota-scura.png)

## Bacheche kanban

Una bacheca si crea con ⌥⌘N, oppure tenendo premuto ⌥ mentre si fa clic su Nuova nota.

![Bacheca con quattro stati e attività con tag e scadenze](docs/bacheca.png)

- **Stati:** le colonne si aggiungono, si riordinano trascinando il titolo e hanno nome, icona e colore propri.
- **Attività:** si trascinano da una colonna all'altra o si spostano con ⌃⌘ e le frecce. ⌘Z annulla ogni modifica.
- **Tag a gruppi:** Priorità, Tipo e Persona sono già pronti e se ne possono creare altri. Per aggiungere un tag basta scriverne il nome.
- **Filtri e ordine** separati per ogni bacheca.

Un clic apre l'attività senza lasciare la bacheca:

![Riquadro di un'attività con stato, priorità, tipo, persona, scadenza e note](docs/attivita.png)

Le stesse attività si vedono anche come elenco o sul calendario, in base alla scadenza:

![Le attività della bacheca sul calendario del mese](docs/calendario.png)

## Pagine matematiche

Le formule si scrivono con la sintassi di [Typst](https://typst.app/docs), per esempio `integral_0^2 (x^3 - 3x) dif x`, e la pagina si vede sempre composta. Un clic su un blocco apre il testo da modificare. Il compilatore è dentro l'app e funziona senza connessione; solo i pacchetti aggiuntivi di Typst richiedono la rete.

![Pagina matematica con formule, un integrale calcolato e il grafico di due funzioni](docs/matematica.png)

- **Risultati automatici:** una formula che finisce con `=` riceve il risultato, usando i valori e le funzioni scritti prima. Nell'immagine il −2 dell'integrale lo ha calcolato l'app.
- **Grafici interattivi:** si trascinano, si ingrandiscono e segnano zeri, massimi, minimi e intersezioni.
- **Cursori:** una lettera senza valore, come `a` in `a sin(x)`, diventa un cursore che cambia la curva mentre lo muovi.
- **Riquadro dei simboli** per chi non ricorda la sintassi.
- **Errori isolati:** un blocco sbagliato mostra il messaggio sotto di sé e gli altri restano composti.

## Cartelle, tag e ricerca

- **Cartelle** una dentro l'altra e **cartelle smart**, che raccolgono da sole le note in base a tag, date, checklist, allegati, cartella, note fissate o protette.
- **Tag** scritti nel testo con `#`; dalla barra laterale se ne possono selezionare più di uno.
- **Ricerca** che ignora accenti e maiuscole, con filtri per bacheche, pagine matematiche, checklist, allegati e immagini.
- Vista a elenco o a galleria e note fissate in alto.
- **Finestre separate:** un doppio clic apre una nota da sola; dal menu Finestra si può tenere sempre in primo piano.
- Cestino con recupero entro 30 giorni.
- Nove colori per il tema, dalle Impostazioni.

## Collegamenti tra file

Note, bacheche e pagine matematiche si collegano fra loro. In una nota si scrive `>>` oppure si preme ⌥⌘K; in una bacheca si trascina il file dall'elenco sulla colonna o su un'attività. Il titolo del collegamento segue quello del file. Con ⌘ clic si apre in una nuova finestra.

## Calendario

Le scadenze delle bacheche possono comparire in Calendario di Apple, anche in un calendario Google aggiunto lì. Titolo, giorno e ora si aggiornano da entrambe le parti. Si sceglie se includere tutte le attività, solo certe bacheche, stati o tag, oppure solo quelle indicate a mano.

## Email

Con l'app Mail aperta si può allegare l'email scelta a una nota, a un'attività o a una pagina. Le **regole** creano da sole un'attività quando arriva un'email da un certo mittente o con certe parole. Coordinator ne ricava titolo, data, ora e dettagli sul Mac, senza servizi esterni, e segna l'attività come «Da controllare».

## Sincronizzazione

L'archivio si può tenere uguale su più Mac con una cartella di Google Drive o di un altro servizio. Se la stessa nota cambia su due Mac, resta la versione più recente e l'altra diventa una copia.

## Importare ed esportare

Coordinator importa testo, Markdown e Typst. Esporta in PDF e Markdown, e in Typst per le pagine matematiche. Stampa e condivisione valgono per tutti i tipi di pagina.

## Dati e privacy

- Le note stanno in `~/Library/Application Support/Coordinator`: un file JSON per nota, con gli allegati accanto. Escono dal Mac solo se scegli una cartella sincronizzata o un calendario online.
- L'app non raccoglie dati e non ha statistiche d'uso.
- **Note protette:** testo e allegati sono cifrati sul disco con AES-GCM e una chiave ricavata dalla password (PBKDF2, 600.000 passaggi). Il titolo resta visibile. Se dimentichi la password, il contenuto non si può recuperare.
- Il microfono serve solo per le registrazioni che avvii tu. I permessi per Calendario e Mail vengono chiesti quando usi quelle funzioni.
- Nella cartella sincronizzata le note protette restano cifrate, le altre no.

## Installazione

[Scarica `Coordinator.dmg`](https://github.com/TommyPuruu/Coordinator/releases/latest/download/Coordinator.dmg), aprilo e trascina **Coordinator** in **Applicazioni**.

L'app non è autenticata da Apple: al primo avvio macOS la blocca. Vai in Impostazioni di Sistema › Privacy e sicurezza e premi **Apri comunque**.

## Limiti noti

- L'interfaccia è solo in italiano.
- Nelle pagine matematiche il testo non si seleziona attraverso più blocchi e manca la ricerca dentro la pagina.
- Le note dentro un'attività sono testo semplice.
- Le regole per le email funzionano solo con l'app Mail aperta e riconoscono date scritte in italiano o in inglese.

## Compilazione

Servono Xcode 27 e [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cp local.env.example local.env   # Team ID e, se serve, percorso di Xcode
./build.sh                       # compila in Debug
./test.sh                        # esegue i test
./dmg.sh                         # crea il DMG con firma generica
```

| Percorso | Contenuto |
|---|---|
| `Sources/Model` | Note, cartelle, bacheche, salvataggio e cifratura |
| `Sources/Editor` | Editor di testo, bacheca, pagina matematica, esportazione |
| `Sources/Sync` | Calendario, cartella condivisa ed email |
| `Sources/Math` | Composizione con Typst, calcoli e motore dei grafici |
| `Sources/UI` | Viste SwiftUI |
| `Resources/AppIcon.icon` | Icona Liquid Glass di Icon Composer |
| `Vendor/typst` | Compilatore Typst 0.15.1, con la sua licenza |
| `Tests` | Test XCTest |

La variabile d'ambiente `COORDINATOR_DATA` indica un'altra cartella per le note, utile per le prove. Altre indicazioni in [docs/sviluppo.md](docs/sviluppo.md).

## Riconoscimenti

Le formule sono composte da [Typst](https://github.com/typst/typst) (Apache 2.0). SF Pro e SF Symbols, usati nell'interfaccia, sono di Apple Inc. Progetto personale, non affiliato ad Apple.

## Licenza

© 2026 TommyPuruu. **Tutti i diritti riservati.** Il codice è pubblico solo per consultazione: copia, modifica, distribuzione e riutilizzo richiedono l'autorizzazione scritta dell'autore. Vedi [LICENSE](LICENSE).
