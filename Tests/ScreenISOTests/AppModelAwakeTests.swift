import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("Schermo acceso")
@MainActor
struct AppModelAwakeTests {
    final class HeldAssertions: PowerAssertionManaging {
        private(set) var heldKinds: Set<PowerAssertionKind> = []
        var failing: Set<PowerAssertionKind> = []

        func acquire(_ kind: PowerAssertionKind, reason: String) throws {
            if failing.contains(kind) {
                throw ScreenISOError.powerAssertionCreateFailed(kind: kind, ioReturn: -1)
            }
            heldKinds.insert(kind)
        }

        func release(_ kind: PowerAssertionKind) throws {
            heldKinds.remove(kind)
        }
    }

    final class IdleLid: LidSleepControlling {
        func isSleepDisabled() async throws -> Bool { false }
        func setSleepDisabled(_ disabled: Bool) async throws {}
        func isSudoRuleActive() async throws -> Bool { false }
    }

    final class ImmediatePolicy: ScreenLockPolicyProviding {
        func currentPolicy() async throws -> ScreenLockPolicyStatus {
            ScreenLockPolicyStatus(policy: .immediate, raw: "screenLock delay is immediate")
        }
    }

    /// Never asked to lock: these tests only switch activities.
    final class UnusedLock: ScreenLockControlling {
        func lockNow() throws -> Int32 {
            Issue.record("The screen must not be locked by a test")
            return 0
        }
        func startScreenSaver() async throws { Issue.record("The screen saver must not be started by a test") }
        func isScreenLocked() throws -> Bool { false }
        func verifyLockSymbol() throws {}
    }

    final class NoEvents: ScreenLockEventObserving {
        func startObserving(_ handler: @escaping @MainActor (ScreenLockEvent) async -> Void) {}
        func stopObserving() {}
    }

    struct DiscardedAudit: AuditLogging {
        func append(_ entry: AuditEntry) throws {}
    }

    final class Battery: BatteryMonitoring {
        var state: BatteryState?

        func currentState() throws -> BatteryState? { state }
        func startObserving(_ handler: @escaping @MainActor () async -> Void) throws {}
        func stopObserving() {}
    }

    /// The duration never elapses: these tests only choose it.
    final class NeverExpires: ExpiryScheduling {
        func schedule(after delay: Duration, _ action: @escaping @MainActor () async -> Void) {}
        func cancel() {}
    }

    final class MemoryLimits: ActivityLimitsStoring {
        private var limits = ActivityLimits()

        func load() -> ActivityLimits { limits }
        func save(_ limits: ActivityLimits) { self.limits = limits }
    }

    /// A controller that touches nothing of the system.
    static func controller(
        assertions: HeldAssertions = HeldAssertions(), battery: Battery = Battery()
    ) -> ActivityController {
        ActivityController(
            powerAssertions: assertions, lidSleep: IdleLid(), lockPolicy: ImmediatePolicy(),
            screenLock: UnusedLock(), lockEvents: NoEvents(), auditLog: DiscardedAudit(), batteryMonitor: battery,
            expiry: NeverExpires(), limitsStore: MemoryLimits())
    }

    let assertions = HeldAssertions()

    private func model() -> AppModel {
        AppModel(controller: Self.controller(assertions: assertions))
    }

    @Test("switching it on and off acts on -d and -i only")
    func onAndOff() {
        let model = model()
        #expect(!model.isAwakeActive)

        model.setAwake(true)
        #expect(model.isAwakeActive)
        #expect(assertions.heldKinds == [.preventDisplaySleep, .preventIdleSystemSleep])

        model.setAwake(false)
        #expect(!model.isAwakeActive)
        #expect(assertions.heldKinds.isEmpty)
    }

    @Test("switching it off leaves an option the user switched on by hand, and the Mac still counts as awake")
    func leavesOthers() {
        let model = model()
        model.setAssertion(.userIsActive, active: true)
        model.setAwake(true)

        model.setAwake(false)

        #expect(assertions.heldKinds == [.userIsActive])
        #expect(!model.isAwakeActive)
        #expect(model.isKeepingAwake)
    }

    @Test("it is on when its options were switched on one by one, and off without one of them")
    func followsTheOptions() {
        let model = model()
        model.setAssertion(.preventDisplaySleep, active: true)
        #expect(!model.isAwakeActive)

        model.setAssertion(.preventIdleSystemSleep, active: true)
        #expect(model.isAwakeActive)
    }

    @Test("a failure is shown, and it does not look on")
    func failure() {
        assertions.failing = [.preventDisplaySleep]
        let model = model()

        model.setAwake(true)

        #expect(!model.isAwakeActive)
        #expect(model.displayedError?.code == "power_assertion_create_failed")
    }
}
