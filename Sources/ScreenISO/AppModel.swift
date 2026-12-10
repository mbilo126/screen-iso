import AppKit
import Foundation
import Observation
import ScreenISOCore

@MainActor
@Observable
final class AppModel {
    let controller: ActivityController
    let updates: UpdateMonitor
    let saverPicker: ScreenSaverPicker

    private(set) var status: SystemStatus?
    private(set) var statusError: DisplayedError?
    private(set) var isLoadingStatus = false

    private(set) var actionError: DisplayedError?
    private(set) var busyAction: String?
    private(set) var saverNeedsUpdate = false
    /// The value just requested from the SleepDisabled switch, shown until the system status is read again.
    private(set) var pendingSleepDisabled: Bool?
    private(set) var menuBarIconHidden = false
    private(set) var claudeSkill = ClaudeSkillStatus.unknown

    @ObservationIgnored private let statusReader: SystemStatusReader
    @ObservationIgnored private let sudoersInstaller: any SudoersRuleInstalling
    @ObservationIgnored private let saverInstaller: ScreenSaverInstaller
    @ObservationIgnored private let menuBarIcon: MenuBarIcon
    @ObservationIgnored private let relauncher: AppRelauncher
    @ObservationIgnored private let claudeSkillSetup: ClaudeSkillSetup
    @ObservationIgnored private var launched = false

    init(
        controller: ActivityController = .live(),
        statusReader: SystemStatusReader = .live(),
        sudoersInstaller: any SudoersRuleInstalling = AppleScriptSudoersInstaller(),
        saverInstaller: ScreenSaverInstaller = ScreenSaverInstaller(),
        menuBarIcon: MenuBarIcon = MenuBarIcon(),
        relauncher: AppRelauncher = AppRelauncher(),
        updates: UpdateMonitor = UpdateMonitor(),
        saverPicker: ScreenSaverPicker = ScreenSaverPicker(),
        claudeSkillSetup: ClaudeSkillSetup = ClaudeSkillSetup()
    ) {
        self.controller = controller
        self.statusReader = statusReader
        self.sudoersInstaller = sudoersInstaller
        self.saverInstaller = saverInstaller
        self.menuBarIcon = menuBarIcon
        self.relauncher = relauncher
        self.updates = updates
        self.saverPicker = saverPicker
        self.claudeSkillSetup = claudeSkillSetup
    }

    // MARK: - Derived state

    var isBusy: Bool { busyAction != nil }

    /// True while an assertion or `SleepDisabled` keeps the Mac awake.
    var isKeepingAwake: Bool {
        !controller.activeAssertions.isEmpty || status?.sleepDisabled == true
    }

    var displayedError: DisplayedError? {
        actionError ?? controller.lastError.map { DisplayedError($0) }
    }

    var systemIssues: [SystemIssue] {
        guard let status else { return [] }
        return SystemIssue.all(
            status: status, menuBarIconHidden: menuBarIconHidden, saverNeedsUpdate: saverNeedsUpdate)
    }

    var systemSummary: SystemSummary {
        SystemSummary(busyAction: busyAction, issueCount: systemIssues.count, updates: updates.state)
    }

    func lockBlockingReason(_ mode: LockMode) -> String? {
        LockGate.blockingReason(LockGate.Input(status: status, mode: mode, busy: isBusy))
    }

    // MARK: - Lifecycle

    func launch() {
        guard !launched else { return }
        launched = true
        // A menu bar agent has no windows most of the time; macOS must not reclaim it while it holds assertions.
        ProcessInfo.processInfo.disableAutomaticTermination("ScreenISO menu bar agent")
        syncClaudeSkill()
        // `SleepDisabled` is read from the system: after a limit switched it off the panel must read it again.
        controller.onAutomaticSwitchOff = { [weak self] in
            await self?.refreshStatus()
        }
        Task {
            await controller.startLimits()
        }
        Task {
            await refreshStatus()
        }
        Task {
            // The status item is created after launch and its window takes a moment to report whether it is drawn.
            try await Task.sleep(for: .seconds(2))
            refreshMenuBarIcon()
        }
        Task {
            await updates.watch()
        }
    }

    func refreshMenuBarIcon() {
        menuBarIconHidden = menuBarIcon.isHidden
    }

    func refreshStatus() async {
        refreshMenuBarIcon()
        refreshClaudeSkill()
        guard !isLoadingStatus else { return }
        isLoadingStatus = true
        defer { isLoadingStatus = false }
        do {
            let current = try await statusReader.read()
            status = current
            saverNeedsUpdate = try current.screenSaverInstalled && !saverInstaller.isInstalledCopyCurrent()
            statusError = nil
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("status_read_failed code=\(failure.code, privacy: .public)")
            statusError = failure
        }
    }

    // MARK: - Activities

    func isAssertionActive(_ kind: PowerAssertionKind) -> Bool {
        controller.activeAssertions.contains(kind)
    }

    /// True when everything `Schermo acceso` switches on is active, whatever else is.
    var isAwakeActive: Bool {
        controller.activeAssertions.isSuperset(of: PowerAssertionKind.keepAwake)
    }

    /// Leaves the other assertions as they are: `Schermo acceso` switches off only what it switches on.
    func setAwake(_ active: Bool) {
        actionError = nil
        do {
            try controller.setAssertions(PowerAssertionKind.keepAwake, active: active)
        } catch {
            // The controller keeps the error in `lastError`, which the panel shows.
            AppLog.app.error("awake_change_failed code=\(ScreenISOError(error).code, privacy: .public)")
        }
    }

    func setAssertion(_ kind: PowerAssertionKind, active: Bool) {
        actionError = nil
        do {
            try controller.setAssertion(kind, active: active)
        } catch {
            // The controller keeps the error in `lastError`, which the panel shows.
            AppLog.app.error("assertion_change_failed code=\(ScreenISOError(error).code, privacy: .public)")
        }
    }

    func setSleepDisabled(_ disabled: Bool) async {
        actionError = nil
        pendingSleepDisabled = disabled
        busyAction = disabled ? "Disattivazione dello stop" : "Riattivazione dello stop"
        defer {
            busyAction = nil
            pendingSleepDisabled = nil
        }
        do {
            try await controller.setSleepDisabled(disabled)
        } catch {
            AppLog.app.error("sleep_disabled_change_failed code=\(ScreenISOError(error).code, privacy: .public)")
        }
        await refreshStatus()
    }

    // MARK: - Limits

    /// A failure stays in the controller, which the panel shows.
    func setDuration(_ duration: ActivityDuration?) async {
        actionError = nil
        do {
            try await controller.setDuration(duration)
        } catch {
            AppLog.app.error("duration_change_failed code=\(ScreenISOError(error).code, privacy: .public)")
        }
    }

    func stepBatteryThreshold(up: Bool) async {
        actionError = nil
        await controller.setBatteryThreshold(BatteryThreshold.stepped(controller.limits.batteryThreshold, up: up))
    }

    // MARK: - Lock

    func lock(_ mode: LockMode) async {
        guard lockBlockingReason(mode) == nil else { return }
        actionError = nil
        busyAction = "Blocco dello schermo"
        defer { busyAction = nil }
        do {
            try await controller.lock(mode)
        } catch {
            AppLog.app.error("lock_failed code=\(ScreenISOError(error).code, privacy: .public)")
        }
        await refreshStatus()
    }

    // MARK: - Setup actions

    func installSudoRule() async {
        await perform("Installazione della regola") {
            try await self.sudoersInstaller.install(forUser: NSUserName())
        }
    }

    func removeSudoRule() async {
        await perform("Rimozione della regola") {
            try await self.sudoersInstaller.remove()
        }
    }

    /// A failure stays in the picker, next to what was chosen.
    func chooseScreenSaver(_ option: ScreenSaverOption) async {
        guard !isBusy else { return }
        actionError = nil
        busyAction = "Scelta del salvaschermo"
        defer { busyAction = nil }
        await saverPicker.choose(option)
        await refreshStatus()
    }

    func chooseCommunitySaver(_ saver: CommunitySaver) async {
        guard !isBusy else { return }
        actionError = nil
        busyAction = saverPicker.isInstalled(saver) ? "Scelta del salvaschermo" : "Download di \(saver.name)"
        defer { busyAction = nil }
        await saverPicker.choose(saver)
        await refreshStatus()
    }

    // MARK: - Claude Code skill

    func refreshClaudeSkill() {
        do {
            claudeSkill = .ready(try claudeSkillSetup.installer().state())
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("claude_skill_read_failed code=\(failure.code, privacy: .public)")
            claudeSkill = .failed(failure)
        }
    }

    /// At launch: a skill the user installed follows the version of the app. One never installed stays absent.
    func syncClaudeSkill() {
        refreshClaudeSkill()
        guard case .ready(.outdated) = claudeSkill else { return }
        do {
            try claudeSkillSetup.installer().install()
            AppLog.app.info("claude_skill_synced")
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("claude_skill_sync_failed code=\(failure.code, privacy: .public)")
            claudeSkill = .failed(failure)
            return
        }
        refreshClaudeSkill()
    }

    func installClaudeSkill() async {
        await perform("Installazione della skill") {
            try self.claudeSkillSetup.installer().install()
        }
    }

    func removeClaudeSkill() async {
        await perform("Rimozione della skill") {
            try self.claudeSkillSetup.installer().remove()
        }
    }

    func updateScreenSaver() async {
        await perform("Aggiornamento dei salvaschermi") {
            try await self.saverInstaller.install()
            // A saver that was chosen and missing is in use again.
            self.saverPicker.load()
        }
    }

    /// Brings the icon back into view. AppKit reads the position when it creates the icon, and removing and
    /// inserting a `MenuBarExtra` again blocks the main thread on macOS 26.6: the app starts a new copy and quits.
    func showMenuBarIcon() async {
        actionError = nil
        menuBarIcon.savePositionNextToSystemIcons()
        await relaunch()
    }

    // MARK: - Updates

    /// Installs on request only. The assertions stay active while `brew` works and are released at the restart.
    func installUpdate() async {
        guard let version = updates.availableVersion, !isBusy else { return }
        actionError = nil
        busyAction = "Aggiornamento alla \(version)"
        do {
            try await updates.install()
        } catch {
            busyAction = nil
            let failure = DisplayedError(error)
            AppLog.app.error("update_install_failed code=\(failure.code, privacy: .public)")
            actionError = failure
            return
        }
        AppLog.app.info("update_installed version=\(version.description, privacy: .public)")
        await relaunch()
    }

    /// Releases the assertions first, as `quit()` does, then starts a new copy of the app and quits this one.
    private func relaunch() async {
        do {
            try controller.setAllAssertions(active: false)
        } catch {
            busyAction = nil
            AppLog.app.error("relaunch_release_failed code=\(ScreenISOError(error).code, privacy: .public)")
            return
        }
        busyAction = "Riavvio di ScreenISO"
        do {
            try await relauncher.launchNewInstance()
        } catch {
            busyAction = nil
            let failure = DisplayedError(error)
            AppLog.app.error("relaunch_failed code=\(failure.code, privacy: .public)")
            actionError = failure
            return
        }
        AppLog.app.info("app_relaunched")
        NSApplication.shared.terminate(nil)
    }

    func openLockScreenSettings() {
        actionError = nil
        do {
            try SystemSettings.open(LockScreenSettingsPane.url)
        } catch {
            actionError = DisplayedError(error)
        }
    }

    func openAuditLog() {
        let url = FileAuditLog.defaultURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            actionError = DisplayedError(AppError.auditLogMissing(path: url.path))
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Releases the assertions first, so the audit log records that they ended with the app. A failure is shown
    /// and the app stays open; the assertions are no longer tracked after it, so a second attempt quits.
    func quit() {
        actionError = nil
        do {
            try controller.setAllAssertions(active: false)
        } catch {
            AppLog.app.error("quit_release_failed code=\(ScreenISOError(error).code, privacy: .public)")
            return
        }
        AppLog.app.info("app_quit")
        NSApplication.shared.terminate(nil)
    }

    private func perform(_ label: String, _ action: @MainActor () async throws -> Void) async {
        actionError = nil
        busyAction = label
        defer { busyAction = nil }
        do {
            try await action()
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("action_failed action=\(label, privacy: .public) code=\(failure.code, privacy: .public)")
            actionError = failure
        }
        await refreshStatus()
    }
}
