import Foundation
import Observation

public struct ActiveLock: Equatable, Sendable {
    public var lockId: UUID
    public var lockedAt: Date
    public var mode: LockMode
    public var method: LockMethod
}

public enum LockPhase: Equatable, Sendable {
    case unlocked
    case locking(lockId: UUID)
    case locked(ActiveLock)
}

public struct LockConfirmationPolicy: Equatable, Sendable {
    public var interval: Duration
    public var timeout: Duration

    public init(interval: Duration = .milliseconds(250), timeout: Duration = .seconds(5)) {
        self.interval = interval
        self.timeout = timeout
    }

    /// Number of waits between checks; the screen is checked once more than this.
    public var waits: Int { max(1, Int((timeout / interval).rounded(.up))) }
}

/// Holds the keep-awake activities the user switched on and locks the screen on request. The two are independent:
/// locking and unlocking never switch an activity off. It stays until it is switched off, the app quits, or one of
/// the two limits the user chose is reached: a duration and a battery charge.
@MainActor
@Observable
public final class ActivityController {
    public private(set) var activeAssertions: Set<PowerAssertionKind> = []
    public private(set) var lockPhase: LockPhase = .unlocked
    public private(set) var lastError: ScreenISOError?
    public private(set) var limits: ActivityLimits
    /// When the chosen duration switches the activities off. Nil while nothing is counted.
    public private(set) var expiresAt: Date?
    /// Nil on a Mac without a battery, and before the first reading.
    public private(set) var battery: BatteryState?
    /// Nil again as soon as the user switches an activity on.
    public private(set) var lastAutomaticSwitchOff: AutomaticSwitchOff?
    /// Called after a limit switched the activities off, for whoever shows a state read from the system.
    @ObservationIgnored public var onAutomaticSwitchOff: (@MainActor () async -> Void)?

    @ObservationIgnored private let powerAssertions: any PowerAssertionManaging
    @ObservationIgnored private let lidSleep: any LidSleepControlling
    @ObservationIgnored private let lockPolicy: any ScreenLockPolicyProviding
    @ObservationIgnored private let screenLock: any ScreenLockControlling
    @ObservationIgnored private let lockEvents: any ScreenLockEventObserving
    @ObservationIgnored private let auditLog: any AuditLogging
    @ObservationIgnored private let batteryMonitor: any BatteryMonitoring
    @ObservationIgnored private let expiry: any ExpiryScheduling
    @ObservationIgnored private let limitsStore: any ActivityLimitsStoring
    @ObservationIgnored private let confirmation: LockConfirmationPolicy
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    @ObservationIgnored private var lockSignalReceived = false
    @ObservationIgnored private var unlockReceivedWhileLocking = false
    /// `SleepDisabled` as it was last read or set here. It can change outside the app.
    @ObservationIgnored private var lidSleepDisabled = false
    @ObservationIgnored private var batteryAtThreshold = false

    public static let assertionReason = "ScreenISO keep awake"

    public init(
        powerAssertions: any PowerAssertionManaging,
        lidSleep: any LidSleepControlling,
        lockPolicy: any ScreenLockPolicyProviding,
        screenLock: any ScreenLockControlling,
        lockEvents: any ScreenLockEventObserving,
        auditLog: any AuditLogging,
        batteryMonitor: any BatteryMonitoring,
        expiry: any ExpiryScheduling,
        limitsStore: any ActivityLimitsStoring,
        confirmation: LockConfirmationPolicy = LockConfirmationPolicy(),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.powerAssertions = powerAssertions
        self.lidSleep = lidSleep
        self.lockPolicy = lockPolicy
        self.screenLock = screenLock
        self.lockEvents = lockEvents
        self.auditLog = auditLog
        self.batteryMonitor = batteryMonitor
        self.expiry = expiry
        self.limitsStore = limitsStore
        self.confirmation = confirmation
        self.now = now
        self.sleep = sleep
        limits = limitsStore.load()
        activeAssertions = powerAssertions.heldKinds
    }

    public static func live(auditLogURL: URL = FileAuditLog.defaultURL) -> ActivityController {
        let runner = ProcessCommandRunner()
        return ActivityController(
            powerAssertions: IOKitPowerAssertionManager(),
            lidSleep: PmsetLidSleepController(runner: runner),
            lockPolicy: SysadminctlScreenLockPolicyProvider(runner: runner),
            screenLock: SystemScreenLockController(),
            lockEvents: DistributedScreenLockObserver(),
            auditLog: FileAuditLog(url: auditLogURL),
            batteryMonitor: IOKitBatteryMonitor(),
            expiry: TaskExpiryScheduler(),
            limitsStore: PreferencesActivityLimitsStore()
        )
    }

    // MARK: - Activities

    /// Acquires or releases one power assertion and audits the change. Only a limit releases it afterwards.
    public func setAssertion(_ kind: PowerAssertionKind, active: Bool) throws {
        lastError = nil
        guard powerAssertions.heldKinds.contains(kind) != active else { return }
        defer { activityChanged(on: powerAssertions.heldKinds.contains(kind)) }
        do {
            try change(kind, active: active, trigger: .user)
        } catch {
            throw fail(ScreenISOError(error))
        }
    }

    /// `activeAssertions` follows what is really held, also when the change or its audit record fails.
    private func change(
        _ kind: PowerAssertionKind,
        active: Bool,
        trigger: ActivityTrigger,
        details: [String: AuditValue] = [:]
    ) throws {
        defer { activeAssertions = powerAssertions.heldKinds }
        if active {
            try powerAssertions.acquire(kind, reason: Self.assertionReason)
        } else {
            try powerAssertions.release(kind)
        }
        let change: [String: AuditValue] = [
            "kind": .string(kind.rawValue),
            "caffeinateFlag": .string(kind.caffeinateFlag),
            "value": .bool(active),
            "powerAssertions": .string(Self.list(powerAssertions.heldKinds)),
            "trigger": .string(trigger.rawValue),
        ]
        try auditLog.append(
            entry(.powerAssertionChanged, id: UUID(), details: change.merging(details) { value, _ in value }))
    }

    /// Switches every assertion on or off, auditing each real change. All of them are attempted even when one fails.
    public func setAllAssertions(active: Bool) throws {
        try setAssertions(Set(PowerAssertionKind.allCases), active: active)
    }

    /// Switches some assertions on or off and leaves the others as they are. All of them are attempted even when one
    /// fails.
    public func setAssertions(_ kinds: Set<PowerAssertionKind>, active: Bool) throws {
        lastError = nil
        var errors: [ScreenISOError] = []
        for kind in kinds.sorted() {
            do {
                try setAssertion(kind, active: active)
            } catch {
                errors.append(ScreenISOError(error))
            }
        }
        if let failure = ScreenISOError.combining(errors) {
            throw fail(failure)
        }
    }

    /// Changes `pmset disablesleep` on explicit user request. The value stays until it is changed again, also after
    /// the app quits: only a limit switches it off, and only while the app is open.
    public func setSleepDisabled(_ disabled: Bool) async throws {
        lastError = nil
        do {
            guard try await lidSleep.isSudoRuleActive() else {
                throw ScreenISOError.sudoRuleMissing
            }
            let previous = try await lidSleep.isSleepDisabled()
            try await lidSleep.setSleepDisabled(disabled)
            lidSleepDisabled = disabled
            activityChanged(on: disabled)
            try auditLog.append(
                entry(
                    .sleepDisabledChanged,
                    id: UUID(),
                    details: [
                        "value": .bool(disabled),
                        "previousValue": .bool(previous),
                        "trigger": .string(ActivityTrigger.user.rawValue),
                    ]
                )
            )
        } catch {
            throw fail(ScreenISOError(error))
        }
        Log.activity.notice("sleep_disabled_changed value=\(disabled)")
    }

    // MARK: - Limits

    /// Starts watching the battery, and counts the duration for a `SleepDisabled` left on by an earlier run. Called
    /// once, at launch.
    public func startLimits() async {
        var errors: [ScreenISOError] = []
        do {
            lidSleepDisabled = try await lidSleep.isSleepDisabled()
        } catch {
            errors.append(ScreenISOError(error))
        }
        do {
            try batteryMonitor.startObserving { [weak self] in
                await self?.checkBattery()
            }
        } catch {
            errors.append(ScreenISOError(error))
        }
        if let failure = ScreenISOError.combining(errors) {
            _ = fail(failure)
        }
        restartCountdown()
        await checkBattery()
    }

    /// Chooses how long the activities stay on, or nil for no limit. With an activity on, the count starts now.
    public func setDuration(_ duration: ActivityDuration?) async throws {
        lastError = nil
        limits.duration = duration
        limitsStore.save(limits)
        Log.activity.notice("duration_changed seconds=\(duration?.seconds ?? 0)")
        defer { restartCountdown() }
        guard duration != nil else { return }
        do {
            lidSleepDisabled = try await lidSleep.isSleepDisabled()
        } catch {
            throw fail(ScreenISOError(error))
        }
    }

    /// Chooses the charge at which the activities are switched off while the Mac runs on its battery, or nil for
    /// none. A charge that is already there switches them off now.
    public func setBatteryThreshold(_ threshold: Int?) async {
        lastError = nil
        limits.batteryThreshold = threshold
        limitsStore.save(limits)
        Log.activity.notice("battery_threshold_changed percent=\(threshold ?? 0)")
        await checkBattery()
    }

    private var isAnythingOn: Bool {
        !powerAssertions.heldKinds.isEmpty || lidSleepDisabled
    }

    /// Counts the duration from now. With no duration, or with nothing to switch off, there is no count.
    private func restartCountdown() {
        guard let duration = limits.duration, isAnythingOn else {
            expiry.cancel()
            expiresAt = nil
            return
        }
        expiresAt = now().addingTimeInterval(TimeInterval(duration.seconds))
        expiry.schedule(after: .seconds(duration.seconds)) { [weak self] in
            await self?.durationElapsed()
        }
    }

    /// An activity the user switched on counts the duration again. Switching one off leaves the count to the others.
    private func activityChanged(on: Bool) {
        if on {
            lastAutomaticSwitchOff = nil
            restartCountdown()
        } else if !isAnythingOn {
            restartCountdown()
        }
    }

    func durationElapsed() async {
        guard let duration = limits.duration else { return }
        await switchOff(.durationElapsed, details: ["durationSeconds": .number(Double(duration.seconds))])
    }

    /// Switches the activities off when the charge reaches the threshold on battery power. It does so once: an
    /// activity switched on again stays on, until the charge goes back above the threshold or the power adapter is
    /// connected and the threshold is reached again.
    func checkBattery() async {
        let state: BatteryState?
        do {
            state = try batteryMonitor.currentState()
        } catch {
            _ = fail(ScreenISOError(error))
            return
        }
        battery = state
        if let state {
            Log.power.info("battery_read percentage=\(state.percentage) onBattery=\(state.isOnBattery)")
        }
        let wasAtThreshold = batteryAtThreshold
        batteryAtThreshold = false
        guard let state, let threshold = limits.batteryThreshold, state.isOnBattery, state.percentage <= threshold
        else { return }
        batteryAtThreshold = true
        guard !wasAtThreshold else { return }
        await switchOff(
            .batteryLow,
            batteryPercentage: state.percentage,
            details: [
                "batteryPercentage": .number(Double(state.percentage)),
                "batteryThreshold": .number(Double(threshold)),
            ]
        )
    }

    /// The one way an activity ends without a click. Called from a timer or a notification: there is no caller to
    /// rethrow to, so a failure is kept for the panel.
    private func switchOff(
        _ trigger: ActivityTrigger,
        batteryPercentage: Int? = nil,
        details: [String: AuditValue]
    ) async {
        var errors: [ScreenISOError] = []
        var switchedOff = false
        for kind in powerAssertions.heldKinds.sorted() {
            switchedOff = true
            do {
                try change(kind, active: false, trigger: trigger, details: details)
            } catch {
                errors.append(ScreenISOError(error))
            }
        }
        do {
            if try await lidSleep.isSleepDisabled() {
                guard try await lidSleep.isSudoRuleActive() else {
                    throw ScreenISOError.sudoRuleMissing
                }
                try await lidSleep.setSleepDisabled(false)
                switchedOff = true
                let change: [String: AuditValue] = [
                    "value": .bool(false),
                    "previousValue": .bool(true),
                    "trigger": .string(trigger.rawValue),
                ]
                try auditLog.append(
                    entry(.sleepDisabledChanged, id: UUID(), details: change.merging(details) { value, _ in value }))
            }
            lidSleepDisabled = false
        } catch {
            errors.append(ScreenISOError(error))
        }
        expiry.cancel()
        expiresAt = nil
        if switchedOff {
            lastAutomaticSwitchOff = AutomaticSwitchOff(
                trigger: trigger, at: now(), batteryPercentage: batteryPercentage)
            Log.activity.notice("activities_switched_off trigger=\(trigger.rawValue, privacy: .public)")
        }
        if let failure = ScreenISOError.combining(errors) {
            _ = fail(failure)
        }
        await onAutomaticSwitchOff?()
    }

    // MARK: - Lock

    /// Locks the screen and waits for macOS to confirm it. The activities are left exactly as they are, and a
    /// duration that is being counted starts again.
    public func lock(_ mode: LockMode) async throws {
        guard lockPhase == .unlocked else {
            throw fail(.lockAlreadyInProgress)
        }
        let lockId = UUID()
        lockPhase = .locking(lockId: lockId)
        lastError = nil
        Log.activity.info(
            "lock_requested id=\(lockId.uuidString, privacy: .public) mode=\(mode.rawValue, privacy: .public)")

        let policy: ScreenLockPolicyStatus
        let sleepDisabled: Bool
        do {
            policy = try await lockPolicy.currentPolicy()
            guard policy.policy.isCompliant else {
                throw ScreenISOError.screenLockNotImmediate(policy.policy)
            }
            sleepDisabled = try await lidSleep.isSleepDisabled()
        } catch {
            let failure = ScreenISOError(error)
            recordSecondary(
                .preconditionFailed,
                id: lockId,
                details: [
                    "lockMode": .string(mode.rawValue),
                    "errorCode": .string(failure.code),
                    "message": .string(failure.message),
                ]
            )
            lockPhase = .unlocked
            throw fail(failure)
        }

        lockSignalReceived = false
        unlockReceivedWhileLocking = false
        lockEvents.startObserving { [weak self] event in
            await self?.handle(event)
        }

        let method: LockMethod
        do {
            method = try await performLock(mode)
        } catch {
            let failure = ScreenISOError(error)
            lockEvents.stopObserving()
            recordSecondary(
                .lockFailed,
                id: lockId,
                details: [
                    "lockMode": .string(mode.rawValue),
                    "errorCode": .string(failure.code),
                    "message": .string(failure.message),
                ]
            )
            lockPhase = .unlocked
            throw fail(failure)
        }

        let lock = ActiveLock(lockId: lockId, lockedAt: now(), mode: mode, method: method)
        lockPhase = .locked(lock)
        // The user leaves the Mac now: the duration is counted from here.
        lidSleepDisabled = sleepDisabled
        restartCountdown()
        Log.activity.info(
            "screen_locked id=\(lockId.uuidString, privacy: .public) method=\(method.rawValue, privacy: .public)")
        do {
            try auditLog.append(
                entry(
                    .screenLocked,
                    id: lockId,
                    at: lock.lockedAt,
                    details: [
                        "lockMode": .string(mode.rawValue),
                        "lockMethod": .string(method.rawValue),
                        "powerAssertions": .string(Self.list(powerAssertions.heldKinds)),
                        "sleepDisabled": .bool(sleepDisabled),
                        "screenLockPolicy": .string(policy.raw),
                    ]
                )
            )
        } catch {
            // The screen is already locked: undoing it is impossible, so the failure is surfaced, not thrown.
            let failure = ScreenISOError(error)
            Log.audit.fault("audit_write_failed event=screen_locked error=\(failure.message, privacy: .public)")
            lastError = failure
        }

        if unlockReceivedWhileLocking {
            finishFromUnlock(lock)
        }
    }

    private func performLock(_ mode: LockMode) async throws -> LockMethod {
        switch mode {
        case .loginWindow:
            try screenLock.lockNow()
            guard try await waitForLock() else {
                throw ScreenISOError.lockNotConfirmed(lockMode: mode)
            }
            return .loginWindow
        case .screenSaver:
            do {
                try await screenLock.startScreenSaver()
                if try await waitForLock() {
                    return .screenSaver
                }
                Log.lock.notice("screen_saver_lock_not_confirmed fallback=login_window")
            } catch let error as ScreenISOError {
                guard case .screenSaverLaunchFailed = error else { throw error }
                Log.lock.notice("screen_saver_launch_failed fallback=login_window")
            }
            try screenLock.lockNow()
            guard try await waitForLock() else {
                throw ScreenISOError.lockNotConfirmed(lockMode: mode)
            }
            return .loginWindowFallback
        }
    }

    private func waitForLock() async throws -> Bool {
        for wait in 0...confirmation.waits {
            if lockSignalReceived {
                return true
            }
            if try screenLock.isScreenLocked() {
                return true
            }
            if wait < confirmation.waits {
                try await sleep(confirmation.interval)
            }
        }
        return false
    }

    // MARK: - Lock events

    func handle(_ event: ScreenLockEvent) async {
        switch (event, lockPhase) {
        case (.locked, .locking):
            lockSignalReceived = true
        case (.unlocked, .locking):
            unlockReceivedWhileLocking = true
        case (.unlocked, .locked(let lock)):
            finishFromUnlock(lock)
        default:
            Log.activity.debug("screen_lock_event_ignored event=\(event.rawValue, privacy: .public)")
        }
    }

    private func finishFromUnlock(_ lock: ActiveLock) {
        lockEvents.stopObserving()
        let unlockedAt = now()
        lockPhase = .unlocked
        Log.activity.info("screen_unlocked id=\(lock.lockId.uuidString, privacy: .public)")
        do {
            try auditLog.append(
                entry(
                    .screenUnlocked,
                    id: lock.lockId,
                    at: unlockedAt,
                    details: [
                        "lockedDurationSeconds": .number(Self.seconds(from: lock.lockedAt, to: unlockedAt)),
                        "powerAssertions": .string(Self.list(powerAssertions.heldKinds)),
                    ]
                )
            )
        } catch {
            // Called from a notification: there is no caller to rethrow to, so the error is kept for the UI.
            let failure = ScreenISOError(error)
            Log.audit.fault("audit_write_failed event=screen_unlocked error=\(failure.message, privacy: .public)")
            lastError = failure
        }
    }

    // MARK: - Helpers

    private func entry(
        _ event: AuditEvent,
        id: UUID,
        at timestamp: Date? = nil,
        details: [String: AuditValue] = [:]
    ) -> AuditEntry {
        AuditEntry(timestamp: timestamp ?? now(), event: event, sessionId: id, details: details)
    }

    /// Writes an audit entry on a path that is already failing; the primary error wins over the audit error.
    private func recordSecondary(_ event: AuditEvent, id: UUID, details: [String: AuditValue]) {
        do {
            try auditLog.append(entry(event, id: id, details: details))
        } catch {
            Log.audit.fault(
                "audit_write_failed event=\(event.rawValue, privacy: .public) error=\(ScreenISOError(error).message, privacy: .public)"
            )
        }
    }

    private func fail(_ error: ScreenISOError) -> ScreenISOError {
        lastError = error
        Log.activity.error("activity_error code=\(error.code, privacy: .public)")
        return error
    }

    private static func list(_ kinds: Set<PowerAssertionKind>) -> String {
        kinds.sorted().map(\.rawValue).joined(separator: ",")
    }

    private static func seconds(from start: Date, to end: Date) -> Double {
        (end.timeIntervalSince(start) * 1000).rounded() / 1000
    }
}
