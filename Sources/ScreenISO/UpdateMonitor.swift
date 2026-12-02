import Foundation
import Observation
import ScreenISOCore

/// What the panel says about the running version, and when it is checked against the tap.
@MainActor
@Observable
final class UpdateMonitor {
    enum State: Equatable, Sendable {
        /// Not the copy installed by Homebrew: it is neither checked nor updated.
        case notManaged
        case checking
        case upToDate
        case available(SemanticVersion)
        case failed(DisplayedError)
    }

    static let interval: Duration = .seconds(86_400)
    /// The panel states that the version is the latest one: past this age it checks again before saying so.
    static let maxAge: TimeInterval = 3_600

    private(set) var state: State

    @ObservationIgnored private let updater: AppUpdater
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var lastSuccess: Date?
    @ObservationIgnored private var isChecking = false

    init(updater: AppUpdater = AppUpdater(), now: @escaping @MainActor () -> Date = { Date() }) {
        self.updater = updater
        self.now = now
        state = updater.isManagedByHomebrew ? .checking : .notManaged
    }

    var runningVersion: String { updater.runningVersion }

    var availableVersion: SemanticVersion? {
        if case .available(let version) = state { version } else { nil }
    }

    /// Checks at once and then once a day, for as long as the app is open.
    func watch() async {
        guard state != .notManaged else {
            AppLog.app.info("update_check_skipped reason=not_installed_by_homebrew")
            return
        }
        while !Task.isCancelled {
            await check()
            do {
                try await Task.sleep(for: Self.interval)
            } catch {
                return
            }
        }
    }

    /// For the panel being opened: a recent answer is kept, a failed or an old one is asked again.
    func checkIfStale() async {
        if let lastSuccess, now().timeIntervalSince(lastSuccess) < Self.maxAge, !hasFailed { return }
        await check()
    }

    func check() async {
        guard state != .notManaged, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        // An update already found stays on screen, so its button does not disappear under the pointer.
        if availableVersion == nil { state = .checking }
        do {
            let version = try await updater.availableUpdate()
            state = version.map { .available($0) } ?? .upToDate
            lastSuccess = now()
            AppLog.app.info("update_checked available=\(version?.description ?? "none", privacy: .public)")
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("update_check_failed code=\(failure.code, privacy: .public)")
            if availableVersion == nil { state = .failed(failure) }
        }
    }

    func install() async throws {
        try await updater.install()
    }

    private var hasFailed: Bool {
        if case .failed = state { true } else { false }
    }
}
