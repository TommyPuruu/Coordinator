# Note per lo sviluppo

- `./build.sh` compila in Debug, `CONFIG=Release ./build.sh` in Release
- `./test.sh` compila una volta ed esegue tutti i test, con i gruppi indipendenti in parallelo; `ONLY=LinkTests ./build.sh test` ne esegue uno solo
- `TEST_RUNNER_COORDINATOR_SNAPSHOTS=<cartella> ONLY=BoardSnapshots ./build.sh test` disegna le viste della bacheca in file PNG, in chiaro e in scuro (`ONLY=MathTests` per la pagina matematica)

## Dove mettere le mani

- `Sources/Editor/RichText.swift`: caratteri, dimensioni, spaziature
- `Sources/Model/CodeLanguage.swift`: linguaggi del codice; `Sources/Editor/CodeColors.swift`: parole riconosciute e colori
- `Sources/Model/Board.swift`: stati, gruppi di tag e colori con cui parte una bacheca (`Board.standard`); `Sources/Editor/BoardController.swift`: modifiche e annulla
- `Sources/UI/BoardPane.swift`, `BoardColumns.swift`, `BoardList.swift`, `BoardCalendar.swift`, `CardEditor.swift`: pagina, colonne, elenco, calendario e riquadro dell'attività
- `Sources/Model/MathPage.swift`: blocchi della pagina matematica; `Sources/Math`: composizione con Typst (`TypstSource.swift` ha stile e funzioni pronte), simboli, calcoli e motore dei grafici
- `Sources/UI/MathPane.swift`, `GraphBlock.swift`, `GraphPlot.swift`: pagina matematica e grafici; `Sources/Editor/MathController.swift`, `MathTextView.swift`: modifiche e scrittura
- `Vendor/typst`: compilatore Typst 0.15.1 con la sua licenza. Per aggiornarlo si sostituisce il file `typst`
- `FileKind` in `Sources/App/Navigator.swift`: tipi di file del menu ⌥ clic
- `Sources/Model/NoteIcon.swift`: icone disponibili per le note
- `Sources/UI/Theme.swift`: colori del tema; `Sources/UI/SettingsView.swift`: finestra Impostazioni
- `Resources/Assets.xcassets/AccentColor.colorset`: ciano predefinito (deve restare uguale a quello in `Theme.swift`)
- `Sources/Model/Link.swift`: collegamenti a file, attività ed email; `Sources/Editor/Chip.swift` e `Sources/UI/FilePicker.swift`: aspetto e scelta
- `Sources/Sync/Services.swift`: avvia calendario, cartella condivisa ed email, e decide ogni quanto
- `Sources/Sync/CalendarSync.swift`: scelta delle attività e confronto con il calendario; `AppleCalendar` è l'unica parte che usa EventKit
- `Sources/Sync/FolderSync.swift`: unione tra l'archivio e la cartella condivisa
- `Sources/Sync/MailBridge.swift`: richieste all'app Mail; `MailRules.swift`: regole; `MailReader.swift`: titolo, data, ora e dettagli ricavati dal testo
- `calendar.json`, `sync.json` e `mail.json`, accanto alle note, contengono le scelte di questo Mac e non si sincronizzano
- `Sources/UI`: barra laterale, elenco, editor, finestre di dialogo
- `Sources/Model`: note, cartelle, salvataggio, cifratura
- `Tests/PerformanceTests.swift`: misure su un archivio di 1500 note; partono solo con `TEST_RUNNER_COORDINATOR_PERF=1`
- `Resources/AppIcon.icon`: icona, da aprire con Icon Composer
- `showcase.sh`: apre l'app con un archivio dimostrativo separato dalle note personali
