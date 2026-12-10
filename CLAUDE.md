# ScreenISO

App menu bar per macOS: tiene sveglio il Mac con le attività scelte dall'utente (assertion di `caffeinate`, `SleepDisabled`) e blocca lo schermo con il blocco nativo di macOS (password o Touch ID). Attività e blocco sono indipendenti: il blocco non spegne un'attività. La spengono solo l'utente e i due limiti che sceglie lui, la durata e la soglia di batteria.

## Deviazione dallo stack standard

Swift 6 con SwiftPM, SwiftUI (`MenuBarExtra`) per l'app, Objective-C per i bundle dei salvaschermi. Servono API native (IOKit, `login.framework`, ScreenSaver), quindi niente Python o React. Si compila con i soli Command Line Tools, senza Xcode.

## Struttura

- `Sources/ScreenISOCore`: logica (attività di alimentazione, blocco, registro). Nessuna dipendenza dalla UI.
- `Sources/ScreenISO`: app menu bar.
- `Saver/`: i due salvaschermi `.saver`, compilati con clang da `Saver/build.sh`: ScreenISO (Truchet, nella radice) e ScreenISO Clawd (`Saver/Clawd/`). `Saver/verify.sh` li controlla fuori dallo schermo con gli harness in `Saver/Harness/`.
- `assets/logo.svg`: logo. `make icon` ne ricava `Resources/AppIcon.icns`, l'icona dell'app, che è committata.
- `assets/readme/`: immagini del README. Il pannello viene dai frame della pagina "Pannello" del file FigCraft `~/Documents/FigCraft/ScreenISO.figcraft`, esportati a 2x e tagliati dall'alto a 920x1560 (`community-*.png` a tutta altezza); i salvaschermi dalle render di `Saver/verify.sh`, ridotte a 1512 px.
- `Resources/Previews/`: MP4 delle anteprime dei salvaschermi nel pannello, uno per `.saver`, committati. `make previews` li rigenera.
- `Resources/ClaudeSkill/screeniso-salvaschermo/`: skill di Claude Code inclusa nell'app e installata dal pannello in `~/.claude/skills`. Porta Claude Code nel repository dei salvaschermi della community, `mbilo126/screeniso-savers` (copia locale in `~/Documents/Michele/screeniso-savers`), da cui l'app legge il catalogo.
- `packaging/homebrew/`: modello del cask, reso da `scripts/release.sh` e pubblicato nel tap `mbilo126/homebrew-screeniso`.
- `Tests/ScreenISOCoreTests`: test con Swift Testing (`import Testing`). XCTest non è disponibile senza Xcode.

## Comandi

`make lint`, `make format`, `make test`, `make build`, `make icon`, `make previews`, `make release` (pubblica: mai senza richiesta esplicita; `./scripts/release.sh --dry-run` per provare).

## Regole

- I test e gli script non devono mai bloccare lo schermo, eseguire `sudo`, cambiare impostazioni `pmset` o scrivere fuori da una cartella temporanea. Gli effetti di sistema passano da protocolli, con fake nei test.
- Nessuna schermata di blocco custom: l'autenticazione è sempre quella di macOS.
- Nessuna identità di firma disponibile: firma ad-hoc. Per questo il privilegio per `pmset disablesleep` passa da una regola sudoers mirata e non da un helper `SMAppService`.
