<img src="assets/logo.svg" width="96" alt="Logo di ScreenISO">

# ScreenISO

App per la barra dei menu di macOS. Serve quando un processo lungo (per esempio Claude Code) deve continuare a lavorare mentre l'utente è lontano dal Mac: dal pannello si scelgono le attività che tengono sveglio il Mac e si blocca lo schermo con il blocco nativo di macOS. Le due cose sono indipendenti: le attività restano attive finché non vengono spente, a schermo sbloccato come a schermo bloccato. Chi vuole può dare loro una durata o una soglia di batteria. Ogni cambio e ogni blocco vengono scritti in un registro di audit utilizzabile come evidenza per ISO 27001.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/panel-dark.png">
    <img src="assets/readme/panel-light.png" width="260" alt="Pannello di ScreenISO con i moduli Schermo acceso, Attivo da chiuso, Salvaschermo, Durata, Schermata di blocco e Sistema">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/saver-choice-dark.png">
    <img src="assets/readme/saver-choice-light.png" width="260" alt="Pannello con la scelta del salvaschermo aperta sulla linguetta Inclusi">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/system-dark.png">
    <img src="assets/readme/system-light.png" width="260" alt="Pannello con Sistema aperto: controlli, registro di audit, assertion di caffeinate e soglia di batteria">
  </picture>
</p>

<p align="center"><sub>Il pannello nel progetto grafico: chiuso, con la scelta del salvaschermo, con Sistema aperto.</sub></p>

<p align="center">
  <img src="assets/readme/saver-screeniso.png" width="400" alt="Salvaschermo ScreenISO con il motivo Truchet">
  <img src="assets/readme/saver-clawd.png" width="400" alt="Salvaschermo ScreenISO Clawd con l'ora e Clawd al lavoro">
</p>

<p align="center"><sub>I due salvaschermi: ScreenISO e ScreenISO Clawd.</sub></p>

## Cosa fa e cosa non fa

Fa:

- tiene sveglio il Mac con le stesse assertion di `caffeinate` (`-d`, `-i`, `-s`, `-m`, `-u`), attivabili una per una e subito;
- attiva e disattiva `pmset disablesleep`, che tiene sveglio il Mac anche da chiuso;
- su richiesta spegne le attività dopo una durata (10 minuti, 30 minuti, 1 ora, 2 ore) o quando la batteria scende a una soglia;
- blocca lo schermo con la schermata di blocco di macOS, oppure avviando il salvaschermo;
- include due salvaschermi: ScreenISO, con un motivo Truchet, e ScreenISO Clawd, con Clawd che rimbalza sull'ora e dice se Claude Code sta lavorando;
- mostra i salvaschermi della community, fatti dai colleghi con Claude Code e pubblicati nel repository `mbilo126/screeniso-savers`, con il nome di chi li ha fatti, e li installa al clic;
- installa su richiesta una skill di Claude Code con cui chiunque può creare un salvaschermo e proporlo al catalogo;
- verifica che il blocco sia avvenuto davvero, altrimenti lo segnala;
- scrive un registro append-only in formato JSON Lines.

Non fa:

- non mostra una schermata di blocco propria: password e Touch ID sono gestiti da macOS (loginwindow);
- non cambia l'impostazione che fa chiedere la password subito dopo il blocco: la controlla e apre il pannello delle Impostazioni di Sistema dove si cambia;
- non spegne le attività allo sblocco, e senza una durata o una soglia di batteria scelte dall'utente non le spegne mai;
- non sorveglia il processo che sta lavorando: solo il salvaschermo ScreenISO Clawd legge, in sola lettura, se una sessione di Claude Code risulta al lavoro;
- non installa aggiornamenti da sola: li segnala nel pannello e li installa quando lo chiedi. Fa eccezione la skill di Claude Code, che una volta installata segue la versione dell'app;
- non si avvia al login.

## Requisiti

- macOS 14 o successivo (sviluppata e provata su macOS 26.6, Apple silicon).
- Per compilare: Command Line Tools con Swift 6. Xcode non serve.
- Per `SleepDisabled`: un account amministratore per installare la regola sudoers.

## Build

```sh
make build
```

Produce `build/ScreenISO.app`, che contiene:

- `Contents/MacOS/ScreenISO`, compilato in release (solo arm64: senza Xcode SwiftPM non produce binari universali);
- `Contents/Info.plist` con bundle id `it.yellowtech.screeniso`, versione 0.3.0, `LSUIElement` attivo (nessuna icona nel Dock);
- `Contents/Resources/AppIcon.icns`, l'icona dell'app;
- `Contents/Resources/ScreenISOSaver.saver` e `Contents/Resources/ScreenISOClawd.saver`, compilati da `Saver/build.sh`;
- `Contents/Resources/ClaudeSkill/screeniso-salvaschermo`, la skill di Claude Code, copiata da `Resources/ClaudeSkill`.

Lo script `scripts/bundle.sh` si ferma al primo passo che fallisce. La firma è ad-hoc: prima i salvaschermi annidati, poi l'app, infine `codesign --verify --deep --strict`.

I salvaschermi hanno un controllo a parte, che li carica fuori dallo schermo, ne verifica il disegno e il ciclo di vita e salva i PNG in `Saver/build/renders` e `Saver/build/renders-clawd`:

```sh
./Saver/verify.sh --no-video
```

Senza `--no-video` produce anche `Saver/build/preview.mp4` e `Saver/build/preview-clawd.mp4` (serve `ffmpeg`); con `--soak` misura la CPU in una finestra a schermo per 30 secondi per salvaschermo. Non installa niente e non avvia `ScreenSaverEngine`.

Gli altri comandi:

```sh
make lint     # swift format lint --strict
make format   # swift format --in-place
make test     # swift test (Swift Testing)
make icon     # rigenera Resources/AppIcon.icns da assets/logo.svg
make previews # rigenera gli MP4 in Resources/Previews (serve ffmpeg)
```

L'icona è nel repository già generata: `make icon` serve solo quando cambia il logo. Lo stesso vale per gli MP4 delle anteprime nel pannello: `make previews` esegue `Saver/verify.sh`, ne riduce i video e serve solo quando cambia un salvaschermo.

Per leggere lo stato del sistema senza aprire l'interfaccia:

```sh
build/ScreenISO.app/Contents/MacOS/ScreenISO --status
```

Stampa un JSON con la politica di blocco, lo stato di `SleepDisabled`, la regola sudoers, la disponibilità della funzione di blocco e di Touch ID, se almeno uno dei due salvaschermi inclusi è installato (`screenSaverInstalled`), se ne è installato almeno uno della community (`communitySaverInstalled`) e se uno dei salvaschermi di ScreenISO risulta selezionato. È in sola lettura.

## Installazione

### Con Homebrew

```sh
brew install --cask mbilo126/screeniso/screeniso
```

Installa `ScreenISO.app` in `/Applications` da una release di questo repository. Il nome completo aggiunge il tap `mbilo126/screeniso` e autorizza solo questo cask. Serve un Mac Apple silicon con macOS 14 o successivo. È l'unico comando da eseguire nel Terminale: l'app si apre da Spotlight o dalla cartella Applicazioni e il resto si fa dal pannello. Per aggiornare:

```sh
brew update && brew upgrade --cask screeniso
```

In alternativa si aggiorna dal pannello, senza Terminale. La riga della versione, dentro Sistema, mostra quella in esecuzione e dice se è l'ultima disponibile. La copia installata con Homebrew lo controlla da sola: all'avvio, una volta al giorno e all'apertura del pannello se l'ultimo controllo riuscito ha più di un'ora o se l'ultimo è fallito. Il pulsante "Controlla" accanto alla versione controlla subito. Il controllo legge la versione scritta nel cask del tap, con una richiesta HTTPS a `raw.githubusercontent.com` che non invia dati dell'utente e non lascia cookie né cache. Quando la versione nel tap è più recente, Sistema lo segnala anche da chiuso e accanto alla versione compare il pulsante "Aggiorna", che esegue `brew update` e `brew upgrade --cask mbilo126/screeniso/screeniso` e riavvia ScreenISO. `brew update` aggiorna anche gli altri tap dell'utente e serve perché `brew upgrade` da solo può non rileggere il tap e lasciare la versione vecchia. Niente viene installato senza quel clic: il riavvio spegne le opzioni di `caffeinate` attive, che vanno riattivate; `SleepDisabled` resta com'è. Se il controllo non riesce la riga lo dice e offre "Riprova".

Prima di disinstallare, togli la regola sudoers dal pannello (Sistema, "Rimuovi" accanto a "Regola sudoers"): `brew uninstall` non la rimuove.

### Dal sorgente

Dopo `make build`, copia `build/ScreenISO.app` in `/Applications`. Un'app compilata in locale non ha l'attributo di quarantena, quindi Gatekeeper non la blocca. Se copi a mano l'app compilata su un altro Mac, macOS la blocca al primo avvio: va autorizzata da Impostazioni di Sistema, Privacy e sicurezza, "Apri comunque". Una copia compilata dal sorgente mostra la versione ma non controlla gli aggiornamenti: si aggiorna con `git pull` e `make build`.

### Dopo l'installazione

Aprendo l'app compare l'icona `lock.shield` nella barra dei menu e il pannello si apre sotto l'icona, come con un clic. L'icona è piena finché almeno un'attività tiene sveglio il Mac. L'app non ha icona nel Dock: aprirla di nuovo dal Finder o da Spotlight riapre il pannello. Se macOS non disegna l'icona, per esempio perché la barra è piena e la notch la copre, il pannello compare invece in una finestra, con il pulsante che riporta l'icona in vista.

Quando la barra dei menu è piena macOS non disegna le icone che non ci stanno, a partire dalle ultime arrivate: su un Mac con il notch l'icona di ScreenISO può restare nascosta. In quel caso Sistema mostra "Icona nascosta dalla barra" con il pulsante "Mostra", che riavvia ScreenISO e mette l'icona accanto a quelle di sistema. Il riavvio spegne le opzioni di `caffeinate` attive, che vanno riattivate; `SleepDisabled` resta com'è.

## Primo avvio

Il pannello è una pagina sola, a moduli: Schermo acceso e Attivo da chiuso in alto, il salvaschermo al centro, sotto Durata, poi Schermata di blocco e Sistema. Salvaschermo e Sistema hanno una freccia che apre le scelte sul posto, una sezione alla volta. Quello che c'è da sistemare compare dentro Sistema, che da chiuso dice quanti problemi ci sono.

1. **Password subito al blocco.** Se macOS concede un ritardo prima di chiedere la password, lo schermo bloccato potrebbe riaprirsi senza autenticazione. Finché è così il blocco e l'avvio del salvaschermo restano disattivati. ScreenISO non modifica questa impostazione: il pulsante "Impostazioni" accanto a "Password non chiesta subito" apre il pannello delle Impostazioni di Sistema, dove la richiesta della password dopo l'avvio del salvaschermo o lo spegnimento dello schermo va impostata su "Immediatamente". Tornando al pannello di ScreenISO l'avviso sparisce.

2. **Salvaschermi (facoltativo).** Servono solo per il modulo Salvaschermo. La freccia apre la scelta, con un'anteprima per ogni salvaschermo che si anima al passaggio del puntatore: un clic copia i due `.saver` inclusi nell'app in `~/Library/Screen Savers/`, se mancano o sono diversi, e imposta quello scelto per tutti gli schermi e gli spazi. Quello in uso ha il bordo evidenziato. Come funziona la scelta è descritto in "Scelta del salvaschermo". Se non riesce, il pannello dice perché e indica il percorso per farla a mano nelle Impostazioni di Sistema: i salvaschermi stanno nella sezione Altro; su macOS 26 in Sfondo, dietro il pulsante "Salvaschermo…", fino a macOS 15 in un pannello Salvaschermo a sé. Quando in macOS è scelto un altro salvaschermo, il modulo lo dice. Dopo una nuova build dell'app, se uno dei salvaschermi installati è diverso da quello incluso o manca (per esempio dopo l'aggiornamento da una versione che aveva solo ScreenISO), Sistema lo segnala e offre "Aggiorna": sostituisce le copie installate e termina il processo `legacyScreenSaver` dell'utente, che macOS riavvia da solo con il codice nuovo. La scelta ha due linguette, "Inclusi" e "Community": la seconda è descritta in "Salvaschermi della community".

3. **Regola sudoers (facoltativa).** Serve solo per Attivo da chiuso. "Installa", dentro Sistema, mostra il prompt di amministratore di macOS; "Rimuovi" la toglie. Che manchi non conta come un problema da sistemare.

## Come funziona

### Attività

**Schermo acceso** tiene acceso lo schermo e in funzione i processi finché il Mac è aperto. Attiva `-d` e `-i`: con lo schermo acceso macOS non va in stop per inattività, e `-i` copre i casi in cui lo schermo si spegne comunque. Spegnerlo rilascia solo queste due. È acceso quando sono attive entrambe, comunque siano state attivate.

Le opzioni si possono attivare anche una per una, dentro Sistema. Attivarne una crea subito l'assertion IOKit corrispondente, disattivarla la rilascia. Se è attiva qualche opzione ma non entrambe quelle di Schermo acceso, il modulo resta spento e dice quali sono.

| Opzione | Assertion | Effetto |
| --- | --- | --- |
| `-d` | `PreventUserIdleDisplaySleep` | lo schermo non si spegne per inattività |
| `-i` | `PreventUserIdleSystemSleep` | il Mac non va in stop per inattività |
| `-s` | `PreventSystemSleep` | il Mac non va in stop; vale solo con l'alimentatore collegato |
| `-m` | `PreventDiskIdle` | i dischi non vanno in stop |
| `-u` | `UserIsActive` | dichiara l'utente attivo: schermo acceso |

`caffeinate -u` da solo scade dopo 5 secondi; qui l'assertion resta finché l'opzione è attiva.

**Attivo da chiuso** esegue `sudo -n /usr/bin/pmset -a disablesleep 1` o `0`. Con il valore a 1 il Mac non va in stop nemmeno da chiuso. È indipendente da Schermo acceso. Richiede la regola sudoers; senza, il modulo è disattivato. Se `SleepDisabled` risulta comunque attivo (impostato dal Terminale), Sistema lo segnala: installata la regola, si disattiva da Attivo da chiuso.

Senza una durata o una soglia di batteria scelte niente spegne le attività in automatico:

- le assertion di `caffeinate` appartengono al processo dell'app: valgono finché l'app è aperta e l'opzione è attiva. All'avvio sono tutte spente. "Esci da ScreenISO" le rilascia e lo registra; se l'app termina in modo anomalo le rilascia macOS, senza traccia nel registro;
- `SleepDisabled` è un'impostazione di sistema: resta al valore scelto anche dopo aver chiuso l'app e dopo un riavvio.

### Durata e batteria

Due limiti facoltativi, spenti finché non vengono scelti, spengono le attività senza un clic: tutte le opzioni di `caffeinate` attive e `SleepDisabled`. Le scelte restano salvate tra un avvio e l'altro, nelle preferenze dell'app. Valgono solo mentre ScreenISO è aperto.

**Durata** è il modulo sotto il salvaschermo, con i pulsanti 10m, 30m, 1h e 2h. Un clic sulla durata scelta la toglie. Il conto:

- parte quando si accende un'attività, e riparte ogni volta che se ne accende un'altra;
- parte subito se la durata viene scelta con un'attività già accesa, compreso un `SleepDisabled` attivato fuori dall'app;
- riparte da capo a ogni blocco avviato dal pannello, da Salvaschermo come da Schermata di blocco, quando il blocco è confermato. Lo sblocco non lo tocca;
- si ferma quando si spegne l'ultima attività o si toglie la durata;
- all'avvio dell'app parte se `SleepDisabled` era rimasto attivo.

Il modulo dice fino a che ora le attività restano accese e, dopo averle spente, a che ora è successo. Il conto continua mentre il Mac è in stop: una scadenza passata in quel momento scatta al risveglio.

**Batteria scarica** è una riga dentro Sistema, presente solo sui Mac con una batteria. I pulsanti − e + scelgono la soglia, da "Mai" al 50% a passi di 5. Quando il Mac è senza alimentatore e la carica scende alla soglia, ScreenISO spegne le attività. Scatta anche quando si stacca l'alimentatore con la carica già alla soglia, quando si sceglie una soglia pari o superiore alla carica del momento e all'avvio dell'app. Scatta una volta sola: un'attività riaccesa dopo resta accesa, e la soglia torna a valere quando la carica risale sopra o si collega l'alimentatore.

Per spegnere `SleepDisabled` serve la regola sudoers. Se manca, le opzioni di `caffeinate` vengono spente comunque, `SleepDisabled` resta attivo e il pannello mostra l'errore.

### Blocco

I moduli "Schermata di blocco" e "Salvaschermo" bloccano subito lo schermo. Il salvaschermo parte con un clic in qualunque punto del suo modulo, tranne la freccia. Le attività non vengono toccate: quelle attive restano attive durante il blocco e dopo lo sblocco. Se è scelta una durata, il blocco ne fa ripartire il conto.

1. **Controlli.** La politica di blocco deve essere "subito". Se non lo è non succede niente e il registro riceve `precondition_failed`.
2. **Blocco.** "Schermata di blocco" chiama `SACLockScreenImmediate`. "Salvaschermo" avvia `ScreenSaverEngine`; se entro 5 secondi lo schermo non risulta bloccato, ripiega sul blocco diretto. Il blocco è confermato dalla notifica `com.apple.screenIsLocked` o dalla chiave `CGSSessionScreenIsLocked` della sessione grafica. Se non arriva nessuna conferma, il pannello mostra l'errore e il registro riceve `lock_failed`.
3. **Sblocco.** Alla notifica `com.apple.screenIsUnlocked` ScreenISO scrive `screen_unlocked` con la durata del blocco. Non cambia altro.

Vengono registrati solo i blocchi avviati dal pannello, non quelli fatti con la scorciatoia di macOS o partiti per inattività.

### Scelta del salvaschermo

macOS non offre un'API per scegliere il salvaschermo. ScreenISO scrive la scelta dove la tiene macOS, nell'archivio privato degli sfondi (`~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`):

1. legge l'archivio; se non trova voci di salvaschermo nel formato noto si ferma senza modificarlo;
2. ne salva una copia in `~/Library/Application Support/ScreenISO/wallpaper-store-backup.plist`, che ogni scelta sovrascrive;
3. sostituisce solo le voci del salvaschermo, per tutti gli schermi e gli spazi, e lascia quelle dello sfondo come sono; se sfondo e salvaschermo erano un'unica scelta li separa e lo sfondo resta quello;
4. riavvia `WallpaperAgent`, il processo dell'utente che gestisce l'archivio, aspetta due secondi e rilegge la scelta: se macOS non l'ha mantenuta lo segnala;
5. termina `legacyScreenSaver`, che potrebbe avere ancora caricato il salvaschermo precedente.

### Salvaschermi della community

I colleghi creano i propri salvaschermi con Claude Code e li pubblicano nel repository pubblico [`mbilo126/screeniso-savers`](https://github.com/mbilo126/screeniso-savers). Ogni salvaschermo è un bundle `.saver` nativo in Objective-C, come i due inclusi. Entra nel catalogo con una pull request: la CI del repository controlla il manifest, che l'autore dichiarato sia chi ha aperto la pull request e quali simboli importa il binario, poi il maintainer la rivede. Al merge la CI compila il bundle dal sorgente approvato, lo firma ad-hoc, lo pubblica come release (`<id>-v<versione>`, con lo zip e il video di anteprima) e rigenera il catalogo. Le regole per chi crea un salvaschermo sono nel `CLAUDE.md` di quel repository.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/community-dark.png">
    <img src="assets/readme/community-light.png" width="260" alt="Pannello con la linguetta Community: il riquadro per creare un salvaschermo con Claude Code e l'elenco dei salvaschermi dei colleghi, con autore, versione e azione">
  </picture>
</p>

<p align="center"><sub>La linguetta Community nel progetto grafico, con un salvaschermo della community in uso.</sub></p>

Nel pannello i salvaschermi della community stanno nella linguetta "Community" della scelta del salvaschermo, che accanto al nome mostra quanti sono. La scelta si apre sulla linguetta del salvaschermo in uso. In cima c'è il riquadro "Crea il tuo con Claude Code", sotto l'elenco: per ogni salvaschermo l'anteprima, che si anima al passaggio del puntatore, il nome, l'autore e la versione, e a destra l'azione. "Installa" lo scarica e lo sceglie, "Usa" sceglie uno già installato, "Aggiorna" installa la versione nuova, "In uso" segna quello scelto. Un salvaschermo pubblicato da meno di sette giorni e non installato porta l'etichetta "NUOVO". Al passaggio del puntatore compaiono la descrizione, l'account GitHub dell'autore e la versione. Funziona così:

1. **Catalogo.** All'apertura della scelta ScreenISO legge `catalog.json` dal branch `catalog` del repository (`raw.githubusercontent.com`), con la stessa richiesta HTTPS senza dati dell'utente, cookie né cache usata per gli aggiornamenti. Lo rilegge se l'ultima lettura ha più di un'ora o è fallita. Un catalogo con anche una sola voce malformata viene scartato tutto e il pannello lo dice: nomi e identificativi sono derivati dall'identificativo della voce (`ScreenISO-<id>.saver`, `it.yellowtech.screeniso.community.<id>`), quindi una voce non può indicare file fuori dalla cartella dei salvaschermi.
2. **Anteprime.** I video vengono scaricati in `~/Library/Caches/ScreenISO/Previews`, uno per versione, e da lì riusati anche offline.
3. **Installazione.** Un clic su una scheda scarica lo zip della release, ne confronta lo SHA-256 con quello del catalogo e solo se coincide lo estrae in una cartella temporanea. Il contenuto deve essere esattamente il bundle atteso, con identificativo, versione, eseguibile e classe principale uguali a quelli della voce, e la firma deve passare `codesign --verify --strict`. Poi il bundle prende il posto di un'eventuale copia precedente in `~/Library/Screen Savers` con lo stesso scambio in un passo usato per i salvaschermi inclusi, e viene scelto come quelli.
4. **Aggiornamenti.** Quando il catalogo ha una versione più recente di quella installata, la riga mostra "Aggiorna"; il clic installa la versione nuova e la sceglie.

Per provare un catalogo prima di pubblicarlo, chi mantiene il repository può avviare l'app con la variabile d'ambiente `SCREENISO_COMMUNITY_CATALOG_URL` che punta a una copia servita sul Mac, per esempio `http://127.0.0.1:8765/catalog.json`. Oltre a HTTPS viene accettato solo HTTP su loopback (`127.0.0.1`, `localhost`, `::1`), e solo per le voci di un catalogo letto da lì.

Un salvaschermo della community in uso viene riconosciuto anche senza catalogo, dal suo `Info.plist`: il modulo Salvaschermo mostra il suo nome, l'autore scritto nel bundle (`ScreenISOAuthorName`) e l'anteprima salvata. Dal pannello non si rimuove: si toglie cancellando `ScreenISO-<id>.saver` da `~/Library/Screen Savers`.

**Skill di Claude Code.** Il riquadro "Crea il tuo con Claude Code", in cima alla linguetta Community, installa su richiesta la skill `screeniso-salvaschermo` in `~/.claude/skills`. Con la skill installata basta chiedere a Claude Code, da qualunque cartella, "crea un salvaschermo per ScreenISO": la skill trova o clona il repository della community e fa seguire a Claude Code il suo `CLAUDE.md`, che guida la creazione del salvaschermo e, con la conferma dell'utente, apre la pull request (da un fork, se l'utente non ha i permessi di scrittura). La skill sta in `Resources/ClaudeSkill` e viaggia con l'app: a ogni avvio, se è installata ed è diversa da quella inclusa, ScreenISO la sostituisce. Una skill mai installata resta assente. "Rimuovi" la sposta nel Cestino. Senza la cartella `~/.claude` il riquadro dice che Claude Code non risulta installato e non offre niente; una cartella di configurazione spostata con `CLAUDE_CONFIG_DIR` non viene considerata.

### Salvaschermo ScreenISO Clawd

Clawd, la mascotte di Claude Code disegnata a celle come nel banner del terminale, rimbalza sullo schermo come il logo dei lettori DVD: sempre a 45 gradi, girando sui bordi. Al centro c'è l'ora in SF Pro Expanded Thin, larga e sottile, con cifre a larghezza fissa e un leggero alone, color crema su fondo scuro. Sotto Clawd compare "Working…" con lo spinner di Claude Code finché almeno una sessione di Claude Code sta lavorando; altrimenti in alto a destra di Clawd compaiono delle z bianche, ognuna più grande e più in alto della precedente: z, poi zz, poi zzz, e si ricomincia, un passo ogni 0,6 secondi.

Lo stato viene dai file che Claude Code tiene in `~/.claude/sessions/`, uno per processo, con il `pid` e uno `status` che vale `busy`, `idle` o `waiting` (in attesa di un permesso). Conta come "Working" solo `busy`, e solo se il processo esiste ancora: un file rimasto da un processo terminato viene ignorato. I file vengono letti ogni 2 secondi, mai scritti. Vale per le sessioni da terminale come per quelle dell'app desktop di Claude, che scrivono gli stessi file.

Il salvaschermo gira nel processo `legacyScreenSaver`, che è in sandbox ma ha accesso in lettura a tutto il disco (`com.apple.security.temporary-exception.files.absolute-path.read-only` su `/`). Dentro la sandbox `NSHomeDirectory()` è la cartella del container, per questo la home viene letta dal database degli utenti (`getpwuid`).

I log vanno nel log unificato con subsystem `it.yellowtech.screeniso.clawd`:

```sh
log show --last 1h --info --predicate 'subsystem == "it.yellowtech.screeniso.clawd"'
```

## Rilascio

La versione sta in `Resources/Info.plist` (`CFBundleShortVersionString`). Per pubblicarne una nuova si aggiorna quel valore, si committa su `main` e si esegue:

```sh
make release
```

`scripts/release.sh` controlla di essere su `main` con l'albero pulito, compila l'app, crea `build/ScreenISO-<versione>.zip`, verifica che l'app estratta dallo zip abbia ancora una firma valida, crea il tag `v<versione>` e la release su GitHub con lo zip allegato. Poi rigenera il cask dal modello `packaging/homebrew/screeniso.rb.in` e lo pubblica nel tap `mbilo126/homebrew-screeniso`. Se la release esiste già ma il tap è rimasto indietro, lo stesso comando aggiorna solo il tap.

Le chiamate a GitHub usano il token che `gh` ha salvato per l'account `mbilo126`, anche quando l'account attivo è un altro: non serve `gh auth switch`. `main` e il tag vengono inviati a `mbilo126/screen-iso` qualunque sia `origin` della copia locale, e i tag già pubblicati vengono letti da lì.

Per provare tutto senza pubblicare niente:

```sh
./scripts/release.sh --dry-run
```

Lascia lo zip e il cask generato in `build/`.

## Registro di audit

Percorso: `~/Library/Logs/ScreenISO/audit.jsonl`. "Apri" accanto a "Registro di audit", dentro Sistema, lo mostra nel Finder.

Il file è in sola aggiunta, con permessi `0600`. Ogni riga è un oggetto JSON indipendente, scritto con una singola `write` in `O_APPEND` seguita da `fsync`. Le chiavi sono in ordine alfabetico, gli orari in UTC ISO 8601 con i millisecondi.

```json
{"details":{"lockMethod":"screenSaver","lockMode":"screenSaver","powerAssertions":"preventDisplaySleep,preventIdleSystemSleep","screenLockPolicy":"screenLock delay is immediate","sleepDisabled":true},"event":"screen_locked","sessionId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","timestamp":"2027-01-15T08:00:00.250Z"}
```

Campi comuni: `timestamp`, `event`, `sessionId`, `details`. Il `sessionId` è lo stesso per le righe di un blocco, dalla richiesta allo sblocco; ogni altra riga ne ha uno proprio.

| Evento | Dettagli |
| --- | --- |
| `power_assertion_changed` | `kind`, `caffeinateFlag`, `value`, `powerAssertions` (quelle attive dopo il cambio), `trigger` |
| `sleep_disabled_changed` | `value`, `previousValue`, `trigger` |
| `screen_locked` | `lockMode`, `lockMethod` (`loginWindow`, `screenSaver`, `loginWindowFallback`), `powerAssertions`, `sleepDisabled`, `screenLockPolicy` |
| `screen_unlocked` | `lockedDurationSeconds`, `powerAssertions` |
| `precondition_failed` | `lockMode`, `errorCode`, `message` |
| `lock_failed` | `lockMode`, `errorCode`, `message` |

`trigger` dice chi ha fatto il cambio: `user` dal pannello, `duration_elapsed` allo scadere della durata, con `durationSeconds`, `battery_low` alla soglia di batteria, con `batteryPercentage` e `batteryThreshold`. Le righe scritte fino alla versione 0.2.2 non lo hanno: sono tutte cambi fatti dal pannello.

Un blocco completo produce `screen_locked` e `screen_unlocked` con lo stesso `sessionId`. `lockMethod` dice quale meccanismo ha bloccato davvero lo schermo, che può differire dal pulsante premuto. `powerAssertions` e `sleepDisabled` dicono cosa teneva sveglio il Mac in quel momento.

Le versioni precedenti lavoravano a sessioni e scrivevano anche `session_started`, `session_start_failed`, `session_ended`, `session_recovered` e `snapshot_discarded`. Non vengono più scritti, ma le righe già presenti restano nel file.

I log operativi vanno nel log unificato di macOS con subsystem `it.yellowtech.screeniso`:

```sh
log show --last 1h --info --predicate 'subsystem == "it.yellowtech.screeniso"'
```

## Note di sicurezza

**API privata.** Il blocco diretto usa `SACLockScreenImmediate`, caricata con `dlopen` da `/System/Library/PrivateFrameworks/login.framework`. Non è documentata: un aggiornamento di macOS può rimuoverla o cambiarla. Il pannello verifica a ogni apertura che il simbolo sia risolvibile e, se non lo è, disattiva il blocco e l'avvio del salvaschermo.

**Regola sudoers.** `pmset disablesleep` richiede i privilegi di root. Poiché l'app è firmata ad-hoc, non può registrare un helper privilegiato con `SMAppService`; al suo posto c'è una regola sudoers mirata, installata in `/etc/sudoers.d/screeniso` con permessi `0440` e proprietario `root:wheel`:

```
<utente> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Consente all'utente che l'ha installata di eseguire senza password solo quei due comandi esatti, con quegli argomenti. Non consente altri argomenti di `pmset` né altri programmi. Il nome utente viene validato prima di scrivere la regola. L'installazione passa da un unico prompt di amministratore (`osascript ... with administrator privileges`). Il testo della regola è dentro il comando stesso, senza file temporanei che un altro processo potrebbe sostituire; root lo scrive con un nome che `sudo` ignora, lo verifica con `visudo -cf` e solo allora lo rinomina.

Il pannello e `--status` controllano solo che il file della regola esista, senza invocare `sudo`: un tentativo `sudo -n` negato finisce nel log di sistema e sembrerebbe un'escalation fallita. La verifica vera (`sudo -n -l`, che non chiede password e non esegue nulla) avviene a ogni cambio di Attivo da chiuso.

**Firma ad-hoc.** L'app e i salvaschermi sono firmati ad-hoc, senza identità di sviluppatore né notarizzazione. L'integrità del bundle è verificabile con `codesign --verify --deep --strict build/ScreenISO.app`, ma la firma non identifica chi l'ha prodotto: chi installa l'app deve compilarla da sé o fidarsi di chi gliel'ha data.

**Installazione con Homebrew.** Il cask toglie l'attributo di quarantena dall'app dopo averla installata (`xattr -cr`), perché senza notarizzazione Gatekeeper ne bloccherebbe l'avvio. In questo modo macOS non controlla l'app: l'unica verifica è lo `sha256` dello zip scritto nel cask, che garantisce che il file scaricato sia quello pubblicato nella release, non chi l'ha compilato. Chi non vuole fidarsi del binario può compilare dal sorgente.

**Salvaschermi della community.** Sono codice nativo che macOS carica nel processo `legacyScreenSaver`, la cui sandbox permette di leggere tutto il disco (`com.apple.security.temporary-exception.files.absolute-path.read-only` su `/`), di usare la rete in uscita e in ingresso e di caricare codice non firmato da Apple (`com.apple.security.cs.disable-library-validation`): letto con `codesign -d --entitlements` su macOS 26.6. Un salvaschermo malevolo potrebbe quindi leggere file dell'utente e inviarli fuori. Le difese stanno nel repository della community: il binario lo compila solo la CI dal sorgente revisionato, mai chi propone il salvaschermo; la CI rifiuta i binari che importano funzioni di rete, di processo, di lettura di file, di accesso agli appunti o di ricerca dinamica di classi e simboli, o che linkano framework fuori da un elenco ammesso; il maintainer rivede ogni pull request prima del merge. ScreenISO, da parte sua, installa solo lo zip il cui SHA-256 coincide con quello del catalogo e solo il bundle che corrisponde alla voce. La firma resta ad-hoc: garantisce l'integrità del bundle, non chi l'ha prodotto. Chi controlla `mbilo126/screeniso-savers` decide che cosa finisce nel catalogo.

**Skill di Claude Code.** Viene scritta in `~/.claude/skills/screeniso-salvaschermo` solo dopo il clic su "Installa" e non tocca altri file della configurazione di Claude Code. Chiede conferma all'utente prima del push e della pull request.

**Aggiornamenti.** Il controllo legge solo la versione scritta nel cask del tap. L'installazione passa da `brew update` e `brew upgrade`, quindi dalla stessa verifica dell'installazione: lo `sha256` dello zip scritto nel cask. ScreenISO non scarica e non sostituisce file per conto suo. Chi controlla il tap decide che cosa viene installato: per questo l'aggiornamento parte solo su richiesta.

## Limiti noti

- **Attività dimenticate.** Senza una durata o una soglia di batteria, un'attività lasciata attiva resta attiva: con `-d` o `-u` lo schermo non si spegne mai, con `SleepDisabled` il Mac non va in stop nemmeno nello zaino. L'icona piena nella barra dei menu lo ricorda.
- **Durata e soglia di batteria.** Valgono solo con ScreenISO aperto: chiusa l'app, un `SleepDisabled` attivo resta attivo. Il conto e la soglia sono coperti dai test con orologio e batteria finti; sul Mac sono state provate la scelta dal pannello, la lettura della batteria e una durata di 30 minuti attesa per intero, che ha spento `SleepDisabled` con 16 secondi di ritardo sull'ora prevista. Non sono ancora state provate una scadenza passata durante lo stop e lo spegnimento con la batteria arrivata davvero alla soglia.
- **Schermo spento.** Senza `-d` o `-u` macOS spegne lo schermo dopo il tempo impostato per l'inattività, anche con il salvaschermo in corso. Il Mac resta sveglio se è attiva `-i`, `-s` o `SleepDisabled`: in una prova di 40 minuti con `-i` e `-s` lo schermo si è spento dopo 10 minuti e i processi hanno continuato a lavorare.
- **Computer use.** Con lo schermo bloccato macOS non accetta input sintetico e non permette di leggere lo schermo. Un processo che controlla il Mac tramite mouse, tastiera o screenshot non funziona a schermo bloccato; un processo che lavora da terminale sì.
- **Salvaschermo su macOS 26.** I salvaschermi di terze parti girano dentro il processo `legacyScreenSaver`, che ha bug noti segnalati da chi sviluppa salvaschermi. Su 26.6.2, con due display, l'host tiene in vita quattro istanze (due per display), le riavvia a ogni attivazione e ne crea altre due che rilascia allo stop: durante il blocco ne animano sei, anche se a schermo se ne vedono due. ScreenISO non fa uscire il processo (macOS lo rilancerebbe subito con un'istanza che anima senza essere a schermo): allo stop ogni istanza ferma il timer e libera le proprie risorse. Misurato su un MacBook Air M4 in un blocco di due minuti: 4,3% di un core durante il blocco, 0% prima e dopo. Il pulsante "Schermata di blocco" non dipende dal salvaschermo.
- **Stato di Claude Code nel salvaschermo Clawd.** I file in `~/.claude/sessions/` non sono un'interfaccia documentata di Claude Code: il formato è stato letto dalla versione 2.1.331. Se una versione futura lo cambia, Clawd risulta sempre addormentato. Una sessione che aspetta un permesso risulta `waiting`, quindi anche in quel caso Clawd dorme. Una cartella di configurazione spostata con `CLAUDE_CONFIG_DIR` non viene letta. La lettura dall'interno di `legacyScreenSaver` è stata provata su macOS 26.6.2 con il salvaschermo installato: con una sessione `busy` il log riporta `working=1` e la sandbox non nega nessun accesso. I controlli di `Saver/verify.sh` invece caricano il bundle in un processo senza sandbox, con file di sessione finti.
- **CPU del salvaschermo Clawd.** Si muove a 60 fotogrammi al secondo. Misurato con `Saver/verify.sh --soak` in una finestra 1470x956 su un MacBook Air M4: 1,2% di un core. Nel processo `legacyScreenSaver`, con le istanze in più descritte sopra, non è ancora stato misurato.
- **Modulo Salvaschermo.** Su macOS 26.6.2 `ScreenSaverEngine` con la password immediata porta a uno schermo che macOS segnala come bloccato (nel registro `lockMethod` è `screenSaver`). Se su un'altra versione non lo facesse, ScreenISO ripiega sul blocco diretto e il registro riporta `loginWindowFallback`.
- **Scelta del salvaschermo.** Il formato dell'archivio degli sfondi non è documentato: è stato letto su macOS 26.6.2 e una versione futura può cambiarlo. La scrittura è stata provata su una copia dell'archivio vero, con 133 voci: cambiano solo quelle del salvaschermo. Non è ancora stata provata sull'archivio in uso, né su macOS 14 e 15, né su un Mac in cui sfondo e salvaschermo sono un'unica scelta.
- **Salvaschermo selezionato.** macOS non offre un'API per sapere quale salvaschermo è scelto nelle Impostazioni. Il pannello legge la scelta dall'archivio privato degli sfondi (`~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`), nello stesso formato descritto in "Scelta del salvaschermo"; `--status` cerca nello stesso file il nome dei bundle di ScreenISO. Sono controlli indicativi: non disattivano l'avvio del salvaschermo.
- **Icona nella barra dei menu.** macOS legge la posizione di un'icona solo quando la crea, dalla preferenza non documentata `NSStatusItem Preferred Position Item-0` dell'app. Il pulsante "Mostra" scrive quella preferenza e riavvia l'app. Provato su macOS 26.6.2 con una barra piena: l'icona passa da dietro il notch a visibile, e al suo posto macOS nasconde l'icona più a sinistra di un'altra app. Togliere e rimettere l'icona senza riavviare non è praticabile: su macOS 26.6.2 blocca l'app.
- **Aggiornamento dal pannello.** Vale solo per la copia in `/Applications` installata con Homebrew nel prefisso standard `/opt/homebrew`. La sequenza `brew update` e `brew upgrade` è stata provata in un prefisso Homebrew isolato, lanciata da un'app segnaposto firmata ad-hoc. Il percorso completo (clic, sostituzione dell'app in `/Applications`, riavvio) non è ancora stato provato su un'installazione reale: i test coprono il confronto delle versioni, lo stato mostrato nel pannello e le chiamate a `brew` con dei fake. `/Applications` può richiedere a ScreenISO il permesso Gestione app (Impostazioni di Sistema, Privacy e sicurezza). Se `brew` chiede la password di amministratore l'aggiornamento fallisce e il pannello mostra l'errore: in quel caso si aggiorna dal Terminale.
- **Salvaschermi della community.** Il percorso è stato provato il 2 dicembre 2026 su macOS 26.6.2, con il repository ancora privato: pull request accettata dalla CI, release e catalogo pubblicati dopo il merge, catalogo e zip della release serviti in locale con `SCREENISO_COMMUNITY_CATALOG_URL`, installazione e scelta dal pannello, caricamento in `legacyScreenSaver` (l'anteprima nelle Impostazioni di Sistema si anima, il log non riporta errori). Non è provata la lettura del catalogo da `raw.githubusercontent.com`, che richiede il repository pubblico, né un salvaschermo della community avviato a schermo bloccato.
- **Assertion `-s`.** `caffeinate -s` ha effetto solo con l'alimentatore collegato.
- **Assertion `-u`.** Verificato su macOS 26.6.2 che l'assertion `UserIsActive` creata senza timeout resta attiva e senza scadenza; non è stata provata per ore.
- **Regola sudoers.** Provata su macOS 26.6.2: la regola passa `visudo`, viene installata in `/etc/sudoers.d/screeniso` e Attivo da chiuso imposta `disablesleep` a 1 e a 0. Non è verificato come `osascript` si comporta in tutti i casi di annullamento del prompt: l'app riconosce l'errore AppleScript `-128` come annullamento e tratta ogni altro codice come errore.

## Licenza

MIT, vedi [`LICENSE`](LICENSE).
