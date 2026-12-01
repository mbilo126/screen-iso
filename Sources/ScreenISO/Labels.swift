import Foundation
import ScreenISOCore

enum Labels {
    static let allAssertionsTitle = "tutte"
    static let allAssertionsHelp = "Attiva o disattiva tutte le opzioni di caffeinate"
    static let sleepDisabledHelp = "Il Mac non va in stop nemmeno a coperchio chiuso (pmset disablesleep)"
    static let showMenuBarIconTitle = "Mostra icona nella barra dei menu"
    static let menuBarIconHiddenNotice =
        "L'icona di ScreenISO non è visibile nella barra dei menu: la barra è piena. Il pulsante riavvia ScreenISO e mette l'icona accanto a quelle di sistema. Le opzioni di caffeinate attive vengono spente."

    static let updateButtonTitle = "Aggiorna"
    static let updateNotice =
        "L'aggiornamento passa da Homebrew e riavvia ScreenISO: le opzioni di caffeinate attive vengono spente."
    static let updateNotManagedHelp =
        "ScreenISO controlla e installa gli aggiornamenti solo per la copia in Applicazioni installata con Homebrew"

    static func versionLine(running: String, state: UpdateMonitor.State) -> String {
        let version = running.isEmpty ? "Versione sconosciuta" : "Versione \(running)"
        return switch state {
        case .notManaged: "\(version), non installata con Homebrew"
        case .checking: "\(version), controllo degli aggiornamenti"
        case .upToDate: "\(version), è l'ultima disponibile"
        case .available(let latest): "\(version), disponibile la \(latest)"
        case .failed: "\(version), controllo non riuscito"
        }
    }

    static let chooseSaverTitle = "Scegli salvaschermo…"
    static let saverPickerWindowTitle = "Scegli salvaschermo"
    static let saverPickerIntro =
        "È quello che parte con il pulsante Salvaschermo e dopo l'inattività impostata in macOS."
    static let saverPickerNotice =
        "La scelta vale per tutti gli schermi e gli spazi. macOS ricarica lo sfondo, che può sparire per un istante."
    static func saverPickerFallback(_ pane: ScreenSaverSettingsPane) -> String {
        "Si può scegliere a mano. \(pane.selectionHint)"
    }

    static let saverSelected = "In uso"
    static let saverUse = "Usa questo"
    static let saverPreviewMissing = "Anteprima non disponibile"
    static let saverNotSelectedNotice =
        "È selezionato un altro salvaschermo: il pulsante Salvaschermo mostrerà quello."

    static func title(of kind: PowerAssertionKind) -> String {
        let label =
            switch kind {
            case .preventDisplaySleep: "Impedisci lo spegnimento dello schermo"
            case .preventIdleSystemSleep: "Impedisci lo stop per inattività"
            case .preventSystemSleep: "Impedisci lo stop con alimentatore collegato"
            case .preventDiskIdle: "Impedisci lo stop dei dischi"
            case .userIsActive: "Dichiara l'utente attivo e tieni acceso lo schermo"
            }
        return "\(label) (caffeinate \(kind.caffeinateFlag))"
    }

    static func title(of mode: LockMode) -> String {
        switch mode {
        case .loginWindow: "Schermata di blocco"
        case .screenSaver: "Salvaschermo"
        }
    }

    static func description(of policy: ScreenLockPolicy) -> String {
        switch policy {
        case .immediate: "subito"
        case .delay(let seconds): seconds == 1 ? "dopo 1 secondo" : "dopo \(seconds) secondi"
        case .off: "password non richiesta"
        case .unrecognized(let raw): "non riconosciuta (\(raw))"
        }
    }
}
