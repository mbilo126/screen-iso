import Foundation
import ScreenISOCore

enum Labels {
    static let awakeTitle = "Schermo acceso"
    static let awakeHelp =
        "Lo schermo non si spegne e il Mac non va in stop per inattività, a Mac aperto (caffeinate -d -i)"
    static let lidTitle = "Attivo da chiuso"
    static let lidRuleMissing = "Serve la regola sudoers"
    static let sleepDisabledHelp = "Il Mac non va in stop nemmeno da chiuso (pmset disablesleep)"
    static let menuBarIconHiddenNotice =
        "L'icona di ScreenISO non è visibile nella barra dei menu: la barra è piena. Il pulsante riavvia ScreenISO e mette l'icona accanto a quelle di sistema. Le opzioni di caffeinate attive vengono spente."

    static let updateButtonTitle = "Aggiorna"
    static let updateNotice =
        "L'aggiornamento passa da Homebrew e riavvia ScreenISO: le opzioni di caffeinate attive vengono spente."
    static let updateNotManagedHelp =
        "ScreenISO controlla e installa gli aggiornamenti solo per la copia in Applicazioni installata con Homebrew"

    static func awakeDetail(active: Set<PowerAssertionKind>) -> String {
        if active.isSuperset(of: PowerAssertionKind.keepAwake) { return "Non si spegne da solo" }
        if active.isEmpty { return "Stop normale" }
        return "Solo caffeinate " + active.sorted().map(\.caffeinateFlag).joined(separator: " ")
    }

    static func lidDetail(sleepDisabled: Bool, ruleInstalled: Bool) -> String {
        if sleepDisabled { return "Niente stop alla chiusura" }
        return ruleInstalled ? "Stop alla chiusura" : lidRuleMissing
    }

    static let lockScreenTitle = "Schermata\ndi blocco"
    static let systemTitle = "Sistema"

    static func detail(of summary: SystemSummary) -> String {
        switch summary {
        case .busy(let action): action
        case .issues(let count): "\(count) da sistemare"
        case .updateAvailable: "Aggiornamento"
        case .allGood: "Tutto a posto"
        }
    }

    static func title(of issue: SystemIssue) -> String {
        switch issue {
        case .menuBarIconHidden: "Icona nascosta dalla barra"
        case .screenLockNotImmediate: "Password non chiesta subito"
        case .lockFunctionUnavailable: "Blocco di macOS non disponibile"
        case .sleepDisabledWithoutRule: "SleepDisabled attivo senza regola"
        case .saversOutdated: "Salvaschermi da aggiornare"
        }
    }

    static func detail(of issue: SystemIssue) -> String {
        switch issue {
        case .menuBarIconHidden: "Riavvia ScreenISO per mostrarla"
        case .screenLockNotImmediate(let policy): "Ora: \(description(of: policy))"
        case .lockFunctionUnavailable: "I pulsanti di blocco sono disattivati"
        case .sleepDisabledWithoutRule: "Installa la regola per disattivarlo"
        case .saversOutdated: "Diversi da quelli inclusi nell'app"
        }
    }

    static func help(of issue: SystemIssue) -> String {
        switch issue {
        case .menuBarIconHidden: menuBarIconHiddenNotice
        case .screenLockNotImmediate: LockScreenSettingsPane.hint
        case .lockFunctionUnavailable: "La funzione di blocco di macOS non è disponibile"
        case .sleepDisabledWithoutRule: sudoRuleHelp
        case .saversOutdated:
            "I salvaschermi installati sono diversi da quelli inclusi in questa versione dell'app, o ne manca uno"
        }
    }

    /// Nil when there is nothing to do from the panel.
    static func action(of issue: SystemIssue) -> String? {
        switch issue {
        case .menuBarIconHidden: "Mostra"
        case .screenLockNotImmediate: "Impostazioni"
        case .lockFunctionUnavailable: nil
        case .sleepDisabledWithoutRule: "Installa"
        case .saversOutdated: "Aggiorna"
        }
    }

    static let claudeSkillTitle = "Skill di Claude Code"
    static let claudeSkillHelp =
        "Copia in ~/.claude/skills la skill screeniso-salvaschermo: chiedendo a Claude Code un salvaschermo, lo crea nel repository della community e apre la pull request"

    static func claudeSkillDetail(_ state: ClaudeSkillInstaller.State) -> String {
        switch state {
        case .claudeCodeMissing: "Claude Code non risulta installato"
        case .notInstalled: "Installa la skill, poi chiedi a Claude Code di creare un salvaschermo."
        case .outdated: "La skill installata è diversa da quella inclusa nell'app"
        case .installed: "Chiedi a Claude Code: \"crea un salvaschermo per ScreenISO\""
        }
    }

    /// Nil when there is nothing to do from the panel.
    static func claudeSkillAction(_ state: ClaudeSkillInstaller.State) -> String? {
        switch state {
        case .claudeCodeMissing: nil
        case .notInstalled: "Installa"
        case .outdated: "Aggiorna"
        case .installed: "Rimuovi"
        }
    }

    static let sudoRuleHelp =
        "Consente solo pmset -a disablesleep 0 e 1 senza password: serve per cambiare SleepDisabled"
    static let assertionsNotice =
        "Schermo acceso attiva -d e -i. Bloccare lo schermo non le spegne: lo fai tu, la durata o la batteria scarica."

    static let durationTitle = "Durata"
    static let durationHelp =
        "Passato questo tempo ScreenISO spegne le opzioni di caffeinate e SleepDisabled. Il conto parte quando accendi un'attività e riparte a ogni blocco avviato dal pannello. Un clic sulla durata scelta toglie il limite."

    static func title(of duration: ActivityDuration) -> String {
        switch duration {
        case .tenMinutes: "10m"
        case .thirtyMinutes: "30m"
        case .oneHour: "1h"
        case .twoHours: "2h"
        }
    }

    static func spokenTitle(of duration: ActivityDuration) -> String {
        switch duration {
        case .tenMinutes: "10 minuti"
        case .thirtyMinutes: "30 minuti"
        case .oneHour: "1 ora"
        case .twoHours: "2 ore"
        }
    }

    static func durationDetail(
        duration: ActivityDuration?, expiresAt: Date?, lastSwitchOff: AutomaticSwitchOff?
    ) -> String {
        if let expiresAt { return "Fino alle \(time(expiresAt))" }
        if let lastSwitchOff, lastSwitchOff.trigger == .durationElapsed {
            return "Spente alle \(time(lastSwitchOff.at))"
        }
        return duration == nil ? "Senza limite" : "Dall'accensione"
    }

    static let batteryTitle = "Batteria scarica"
    static let batteryLower = "Abbassa la soglia"
    static let batteryRaise = "Alza la soglia"
    static let batteryHelp =
        "Quando il Mac è senza alimentatore e la carica scende a questa percentuale, ScreenISO spegne le opzioni di caffeinate e SleepDisabled. Vale finché ScreenISO è aperto."

    static func batteryValue(_ threshold: Int?) -> String {
        threshold.map { "\($0)%" } ?? "Mai"
    }

    static func batteryDetail(threshold: Int?, lastSwitchOff: AutomaticSwitchOff?) -> String {
        if let lastSwitchOff, lastSwitchOff.trigger == .batteryLow, let percentage = lastSwitchOff.batteryPercentage {
            return "Spente alle \(time(lastSwitchOff.at)), al \(percentage)%"
        }
        guard let threshold else { return "Non spegne le attività" }
        return "Spegne le attività al \(threshold)%"
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func versionTitle(running: String, state: UpdateMonitor.State) -> String {
        if case .available(let latest) = state { return "Versione \(latest) disponibile" }
        return running.isEmpty ? "Versione sconosciuta" : "Versione \(running)"
    }

    static func versionDetail(running: String, state: UpdateMonitor.State) -> String {
        switch state {
        case .notManaged: "Non installata con Homebrew"
        case .checking: "Controllo in corso"
        case .upToDate: "Ultima disponibile"
        case .available: "In esecuzione la \(running)"
        case .failed: "Controllo non riuscito"
        }
    }

    static let saverChooseHelp = "Scegli il salvaschermo"
    static let saverOther = "Un altro, scelto in macOS"
    static let saverNotInstalled = "Non installato, scegline uno"
    static let saverLoading = "Lettura della scelta"
    static let saverUnreadable = "Scelta non leggibile"
    static let saverPickerNotice = "Vale per tutti gli schermi e gli spazi. Lo sfondo può sparire per un istante."

    static func saverPickerFallback(_ pane: ScreenSaverSettingsPane) -> String {
        "Si può scegliere a mano. \(pane.selectionHint)"
    }

    static let saverSelected = "In uso"
    static let saverPreviewMissing = "Anteprima non disponibile"
    static let communityEmpty = "Nessun salvaschermo pubblicato per ora."
    static let communityLoading = "Lettura del catalogo"

    static let tabIncluded = "Inclusi"
    static let tabCommunity = "Community"
    static let communityNew = "NUOVO"
    static let createYourOwnTitle = "Crea il tuo con Claude Code"

    static func communityMeta(_ saver: CommunitySaver) -> String {
        "\(saver.author.name) · \(saver.version)"
    }

    /// The saver in use, as the module shows it: with its author when its bundle says who it is.
    static func communityInUse(_ saver: InstalledCommunitySaver) -> String {
        saver.author.map { "\(saver.name), di \($0)" } ?? saver.name
    }

    static func communityAction(installed: Bool, hasUpdate: Bool) -> String {
        if hasUpdate { return "Aggiorna" }
        return installed ? "Usa" : "Installa"
    }

    static func communityActionHelp(installed: Bool, hasUpdate: Bool) -> String {
        if hasUpdate { return "Scarica la versione nuova e la usa" }
        return installed ? "Lo usa come salvaschermo" : "Lo scarica e lo usa come salvaschermo"
    }

    static func communityHelp(_ saver: CommunitySaver) -> String {
        "\(saver.summary) Di \(saver.author.name) (@\(saver.author.github)), versione \(saver.version)."
    }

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
