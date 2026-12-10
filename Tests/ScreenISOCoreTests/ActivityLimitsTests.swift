import Foundation
import Testing

@testable import ScreenISOCore

@MainActor
@Suite("ActivityController duration")
struct ActivityControllerDurationTests {
    static func date(after seconds: TimeInterval) -> Date {
        ActivityHarness.startDate.addingTimeInterval(seconds)
    }

    @Test("with no duration nothing is counted")
    func noDuration() async throws {
        let harness = try ActivityHarness()
        defer { harness.cleanUp() }

        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        try await harness.controller.setSleepDisabled(true)
        try await harness.controller.lock(.screenSaver)

        #expect(harness.controller.expiresAt == nil)
        #expect(harness.expiry.delays.isEmpty)
    }

    @Test("an activity switched on is counted from that moment")
    func countsFromSwitchOn() async throws {
        let harness = try ActivityHarness()
        defer { harness.cleanUp() }
        try await harness.controller.setDuration(.thirtyMinutes)
        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)

        harness.clock.advance(by: 60)
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        #expect(harness.controller.expiresAt == Self.date(after: 60 + 1800))
        #expect(harness.expiry.delays == [.seconds(1800)])
    }

    @Test("a duration chosen while an assertion is held is counted from the choice")
    func countsFromChoice() async throws {
        let harness = try ActivityHarness()
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventIdleSystemSleep, active: true)

        harness.clock.advance(by: 300)
        try await harness.controller.setDuration(.oneHour)

        #expect(harness.controller.expiresAt == Self.date(after: 300 + 3600))
        #expect(harness.expiry.delays == [.seconds(3600)])
    }

    @Test("SleepDisabled switched on outside the app is counted too")
    func countsSleepDisabledSetElsewhere() async throws {
        let harness = try ActivityHarness(lid: FakeLidSleep(sleepDisabled: true))
        defer { harness.cleanUp() }

        try await harness.controller.setDuration(.tenMinutes)

        #expect(harness.controller.expiresAt == Self.date(after: 600))
    }

    @Test("at launch a SleepDisabled left on by an earlier run is counted")
    func launch() async throws {
        let harness = try ActivityHarness(
            lid: FakeLidSleep(sleepDisabled: true), limits: ActivityLimits(duration: .twoHours))
        defer { harness.cleanUp() }
        #expect(harness.controller.expiresAt == nil)

        await harness.controller.startLimits()

        #expect(harness.controller.expiresAt == Self.date(after: 7200))
        #expect(harness.controller.lastError == nil)
    }

    @Test("when the duration elapses every assertion and SleepDisabled are switched off, and the audit log says why")
    func elapsed() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .thirtyMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertions(PowerAssertionKind.keepAwake, active: true)
        try await harness.controller.setSleepDisabled(true)
        let recorder = CallRecorder()
        harness.controller.onAutomaticSwitchOff = { recorder.record("switchedOff") }

        harness.clock.advance(by: 1800)
        await harness.expiry.fire()

        #expect(harness.power.heldKinds.isEmpty)
        #expect(harness.controller.activeAssertions.isEmpty)
        #expect(harness.lid.setCalls == [true, false])
        #expect(!harness.lid.sleepDisabled)
        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
        #expect(harness.controller.lastError == nil)
        #expect(
            harness.controller.lastAutomaticSwitchOff
                == AutomaticSwitchOff(trigger: .durationElapsed, at: Self.date(after: 1800), batteryPercentage: nil))
        #expect(recorder.calls == ["switchedOff"])

        let entries = try harness.auditEntries().suffix(3)
        #expect(entries.map(\.event) == [.powerAssertionChanged, .powerAssertionChanged, .sleepDisabledChanged])
        #expect(entries.allSatisfy { $0.timestamp == Self.date(after: 1800) })
        #expect(
            entries.allSatisfy {
                $0.details["trigger"] == "duration_elapsed" && $0.details["durationSeconds"] == 1800
                    && $0.details["value"] == false
            })
        #expect(entries.last?.details["previousValue"] == true)
    }

    @Test("a change made from the panel is audited as made by the user")
    func userTrigger() async throws {
        let harness = try ActivityHarness()
        defer { harness.cleanUp() }

        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        try await harness.controller.setSleepDisabled(true)
        try harness.controller.setAllAssertions(active: false)

        let entries = try harness.auditEntries()
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { $0.details["trigger"] == "user" && $0.details["durationSeconds"] == nil })
        #expect(harness.controller.lastAutomaticSwitchOff == nil)
    }

    @Test("an activity switched on counts again, one switched off leaves the count, the last one drops it")
    func followsTheActivities() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .thirtyMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        harness.clock.advance(by: 600)
        try await harness.controller.setSleepDisabled(true)
        #expect(harness.controller.expiresAt == Self.date(after: 600 + 1800))

        harness.clock.advance(by: 60)
        try harness.controller.setAssertion(.preventDisplaySleep, active: false)
        #expect(harness.controller.expiresAt == Self.date(after: 600 + 1800))
        #expect(harness.expiry.isPending)

        try await harness.controller.setSleepDisabled(false)
        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
        #expect(harness.controller.lastAutomaticSwitchOff == nil)
    }

    @Test("an assertion that could not be acquired is not counted")
    func failedSwitchOn() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .thirtyMinutes))
        defer { harness.cleanUp() }
        harness.power.failingAcquires = [.preventDisplaySleep]

        #expect(throws: ScreenISOError.self) {
            try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        }

        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
    }

    @Test(
        "a lock from the panel counts the duration again, and unlocking leaves the count", arguments: LockMode.allCases)
    func lockCountsAgain(mode: LockMode) async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .oneHour))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventIdleSystemSleep, active: true)

        harness.clock.advance(by: 1200)
        try await harness.controller.lock(mode)

        #expect(harness.controller.expiresAt == Self.date(after: 1200 + 3600))
        #expect(harness.expiry.delays == [.seconds(3600), .seconds(3600)])

        harness.clock.advance(by: 900)
        await harness.events.emit(.unlocked)

        #expect(harness.controller.expiresAt == Self.date(after: 1200 + 3600))
        #expect(harness.expiry.isPending)
        #expect(harness.power.heldKinds == [.preventIdleSystemSleep])
    }

    @Test("a lock counts a SleepDisabled that was switched on outside the app")
    func lockCountsSleepDisabledSetElsewhere() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .tenMinutes))
        defer { harness.cleanUp() }
        harness.lid.sleepDisabled = true

        try await harness.controller.lock(.loginWindow)

        #expect(harness.controller.expiresAt == Self.date(after: 600))
    }

    @Test("with nothing on a lock counts nothing")
    func lockWithNothingOn() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .tenMinutes))
        defer { harness.cleanUp() }

        try await harness.controller.lock(.screenSaver)

        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
    }

    @Test("a lock that fails leaves the count as it is")
    func failedLock() async throws {
        let harness = try ActivityHarness(
            policy: FakeLockPolicy(.delay(seconds: 5), raw: "screenLock delay is 5 seconds"),
            limits: ActivityLimits(duration: .thirtyMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        harness.clock.advance(by: 600)
        await #expect(throws: ScreenISOError.screenLockNotImmediate(.delay(seconds: 5))) {
            try await harness.controller.lock(.screenSaver)
        }

        #expect(harness.controller.expiresAt == Self.date(after: 1800))
        #expect(harness.expiry.delays == [.seconds(1800)])
    }

    @Test("removing the duration drops the count and switches nothing off")
    func removed() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .thirtyMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        #expect(harness.expiry.isPending)

        try await harness.controller.setDuration(nil)

        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
        #expect(harness.power.heldKinds == [.preventDisplaySleep])
    }

    @Test("an activity switched on after the duration elapsed is counted again and clears the note")
    func switchedOnAgain() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .tenMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        harness.clock.advance(by: 600)
        await harness.expiry.fire()
        #expect(harness.controller.lastAutomaticSwitchOff?.trigger == .durationElapsed)

        harness.clock.advance(by: 30)
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        #expect(harness.controller.lastAutomaticSwitchOff == nil)
        #expect(harness.controller.expiresAt == Self.date(after: 630 + 600))
    }

    @Test("without the sudoers rule the assertions are released, SleepDisabled stays on and the failure is shown")
    func elapsedWithoutRule() async throws {
        let harness = try ActivityHarness(
            lid: FakeLidSleep(sleepDisabled: true, sudoRuleActive: false),
            limits: ActivityLimits(duration: .tenMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        await harness.expiry.fire()

        #expect(harness.power.heldKinds.isEmpty)
        #expect(harness.lid.sleepDisabled)
        #expect(harness.lid.setCalls.isEmpty)
        #expect(harness.controller.lastError == .sudoRuleMissing)
        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
        #expect(try harness.auditEvents() == [.powerAssertionChanged, .powerAssertionChanged])
    }

    @Test("an assertion that cannot be released does not stop the others from being switched off")
    func elapsedWithFailure() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .tenMinutes))
        defer { harness.cleanUp() }
        try harness.controller.setAssertions(PowerAssertionKind.keepAwake, active: true)
        try await harness.controller.setSleepDisabled(true)
        harness.power.failingReleases = [.preventDisplaySleep]

        await harness.expiry.fire()

        #expect(harness.power.releaseCalls == [.preventDisplaySleep, .preventIdleSystemSleep])
        #expect(harness.controller.activeAssertions.isEmpty)
        #expect(!harness.lid.sleepDisabled)
        #expect(harness.controller.lastError?.code == "power_assertion_release_failed")
        #expect(harness.controller.lastAutomaticSwitchOff?.trigger == .durationElapsed)
    }

    @Test("the limits are read from the store and every choice is saved")
    func saved() async throws {
        let harness = try ActivityHarness(limits: ActivityLimits(duration: .oneHour, batteryThreshold: 20))
        defer { harness.cleanUp() }
        #expect(harness.controller.limits == ActivityLimits(duration: .oneHour, batteryThreshold: 20))

        try await harness.controller.setDuration(nil)
        await harness.controller.setBatteryThreshold(35)

        #expect(harness.controller.limits == ActivityLimits(duration: nil, batteryThreshold: 35))
        #expect(harness.limitsStore.limits == ActivityLimits(duration: nil, batteryThreshold: 35))
    }
}

@MainActor
@Suite("ActivityController battery threshold")
struct ActivityControllerBatteryTests {
    static func onBattery(_ percentage: Int) -> BatteryState {
        BatteryState(percentage: percentage, isOnBattery: true)
    }

    static func harness(
        _ state: BatteryState?, threshold: Int? = 20, lid: FakeLidSleep = FakeLidSleep()
    ) async throws -> ActivityHarness {
        let harness = try ActivityHarness(
            lid: lid, battery: FakeBattery(state), limits: ActivityLimits(batteryThreshold: threshold))
        await harness.controller.startLimits()
        return harness
    }

    @Test("reaching the threshold on battery switches everything off, and the audit log says why")
    func reached() async throws {
        let harness = try await Self.harness(Self.onBattery(21))
        defer { harness.cleanUp() }
        try harness.controller.setAssertions(PowerAssertionKind.keepAwake, active: true)
        try await harness.controller.setSleepDisabled(true)
        #expect(harness.controller.battery == Self.onBattery(21))

        harness.clock.advance(by: 900)
        await harness.battery.change(to: Self.onBattery(20))

        #expect(harness.power.heldKinds.isEmpty)
        #expect(harness.controller.activeAssertions.isEmpty)
        #expect(harness.lid.setCalls == [true, false])
        #expect(harness.controller.battery == Self.onBattery(20))
        #expect(harness.controller.lastError == nil)
        #expect(
            harness.controller.lastAutomaticSwitchOff
                == AutomaticSwitchOff(
                    trigger: .batteryLow, at: ActivityHarness.startDate.addingTimeInterval(900), batteryPercentage: 20))

        let entries = try harness.auditEntries().suffix(3)
        #expect(entries.map(\.event) == [.powerAssertionChanged, .powerAssertionChanged, .sleepDisabledChanged])
        #expect(
            entries.allSatisfy {
                $0.details["trigger"] == "battery_low" && $0.details["batteryPercentage"] == 20
                    && $0.details["batteryThreshold"] == 20 && $0.details["value"] == false
            })
    }

    @Test(
        "above the threshold, or with the power adapter connected, nothing is switched off",
        arguments: [BatteryState(percentage: 21, isOnBattery: true), BatteryState(percentage: 5, isOnBattery: false)])
    func notReached(state: BatteryState) async throws {
        let harness = try await Self.harness(BatteryState(percentage: 80, isOnBattery: false))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        await harness.battery.change(to: state)

        #expect(harness.power.heldKinds == [.preventDisplaySleep])
        #expect(harness.controller.battery == state)
        #expect(harness.controller.lastAutomaticSwitchOff == nil)
    }

    @Test("it switches off once: an activity switched on again stays on until the threshold is reached again")
    func once() async throws {
        let harness = try await Self.harness(Self.onBattery(21))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        await harness.battery.change(to: Self.onBattery(20))
        #expect(harness.power.heldKinds.isEmpty)

        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        await harness.battery.change(to: Self.onBattery(19))
        #expect(harness.power.heldKinds == [.preventDisplaySleep])
        #expect(harness.controller.lastAutomaticSwitchOff == nil)

        await harness.battery.change(to: BatteryState(percentage: 19, isOnBattery: false))
        #expect(harness.power.heldKinds == [.preventDisplaySleep])

        await harness.battery.change(to: Self.onBattery(19))
        #expect(harness.power.heldKinds.isEmpty)
        #expect(harness.controller.lastAutomaticSwitchOff?.batteryPercentage == 19)
    }

    @Test("a threshold chosen at or above the current charge switches off now")
    func chosenAtCharge() async throws {
        let harness = try await Self.harness(Self.onBattery(30), threshold: nil)
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        await harness.controller.setBatteryThreshold(25)
        #expect(harness.power.heldKinds == [.preventDisplaySleep])

        await harness.controller.setBatteryThreshold(30)
        #expect(harness.power.heldKinds.isEmpty)
        #expect(harness.controller.lastAutomaticSwitchOff?.trigger == .batteryLow)
    }

    @Test("at launch a charge already at the threshold switches off a SleepDisabled left on")
    func launch() async throws {
        let harness = try await Self.harness(Self.onBattery(15), lid: FakeLidSleep(sleepDisabled: true))
        defer { harness.cleanUp() }

        #expect(harness.lid.setCalls == [false])
        #expect(!harness.lid.sleepDisabled)
        #expect(try harness.auditEvents() == [.sleepDisabledChanged])
    }

    @Test("with nothing on, reaching the threshold writes nothing")
    func nothingOn() async throws {
        let harness = try await Self.harness(Self.onBattery(21))
        defer { harness.cleanUp() }

        await harness.battery.change(to: Self.onBattery(20))

        #expect(harness.controller.lastAutomaticSwitchOff == nil)
        #expect(harness.lid.setCalls.isEmpty)
        #expect(try harness.auditEntries().isEmpty)
    }

    @Test("with no threshold nothing is switched off")
    func noThreshold() async throws {
        let harness = try await Self.harness(Self.onBattery(50), threshold: nil)
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        await harness.battery.change(to: Self.onBattery(1))

        #expect(harness.power.heldKinds == [.preventDisplaySleep])
    }

    @Test("on a Mac without a battery nothing is switched off")
    func noBattery() async throws {
        let harness = try await Self.harness(nil)
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)

        await harness.battery.change(to: nil)

        #expect(harness.controller.battery == nil)
        #expect(harness.power.heldKinds == [.preventDisplaySleep])
        #expect(harness.controller.lastError == nil)
    }

    @Test("a battery that cannot be read is shown as an error and switches nothing off")
    func unreadable() async throws {
        let harness = try await Self.harness(Self.onBattery(21))
        defer { harness.cleanUp() }
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        harness.battery.readError = .powerSourceUnavailable(detail: "test")

        await harness.battery.change(to: Self.onBattery(10))

        #expect(harness.controller.lastError == .powerSourceUnavailable(detail: "test"))
        #expect(harness.power.heldKinds == [.preventDisplaySleep])
    }

    @Test("a battery that cannot be watched is shown as an error")
    func unwatchable() async throws {
        let harness = try ActivityHarness(battery: FakeBattery(Self.onBattery(80)))
        defer { harness.cleanUp() }
        harness.battery.observeError = .powerSourceUnavailable(detail: "test")

        await harness.controller.startLimits()

        #expect(harness.controller.lastError == .powerSourceUnavailable(detail: "test"))
        #expect(harness.controller.battery == Self.onBattery(80))
    }

    @Test("the battery switches off what a duration was counting, and the count is dropped")
    func withDuration() async throws {
        let harness = try ActivityHarness(
            battery: FakeBattery(Self.onBattery(21)),
            limits: ActivityLimits(duration: .twoHours, batteryThreshold: 20))
        defer { harness.cleanUp() }
        await harness.controller.startLimits()
        try harness.controller.setAssertion(.preventDisplaySleep, active: true)
        #expect(harness.expiry.isPending)

        await harness.battery.change(to: Self.onBattery(20))

        #expect(harness.controller.expiresAt == nil)
        #expect(!harness.expiry.isPending)
        #expect(harness.controller.lastAutomaticSwitchOff?.trigger == .batteryLow)
    }
}

@Suite("Battery state")
struct BatteryStateTests {
    static func source(
        type: String = "InternalBattery", current: Int, maximum: Int = 100, state: String = "Battery Power"
    ) -> [String: Any] {
        ["Type": type, "Current Capacity": current, "Max Capacity": maximum, "Power Source State": state]
    }

    @Test("reads the charge and the power source of the internal battery, whatever else is listed")
    func internalBattery() {
        let descriptions = [Self.source(type: "UPS", current: 80, state: "AC Power"), Self.source(current: 23)]
        #expect(
            BatteryState.internalBattery(in: descriptions) == BatteryState(percentage: 23, isOnBattery: true))
    }

    @Test("with the power adapter connected the Mac is not on battery")
    func adapter() {
        #expect(
            BatteryState.internalBattery(in: [Self.source(current: 23, state: "AC Power")])
                == BatteryState(percentage: 23, isOnBattery: false))
    }

    @Test("a capacity that is not in percent is scaled")
    func scaled() {
        #expect(
            BatteryState.internalBattery(in: [Self.source(current: 2475, maximum: 5000)])?.percentage == 50)
    }

    @Test("without an internal battery there is no state")
    func none() {
        #expect(BatteryState.internalBattery(in: []) == nil)
        #expect(BatteryState.internalBattery(in: [Self.source(type: "UPS", current: 80)]) == nil)
        #expect(BatteryState.internalBattery(in: [Self.source(current: 0, maximum: 0)]) == nil)
    }
}

@Suite("Battery threshold")
struct BatteryThresholdTests {
    @Test("goes from none to the lowest value, by steps of five, and stops at the highest")
    func up() {
        #expect(BatteryThreshold.stepped(nil, up: true) == 5)
        #expect(BatteryThreshold.stepped(20, up: true) == 25)
        #expect(BatteryThreshold.stepped(50, up: true) == 50)
    }

    @Test("goes down to none and stays there")
    func down() {
        #expect(BatteryThreshold.stepped(20, up: false) == 15)
        #expect(BatteryThreshold.stepped(5, up: false) == nil)
        #expect(BatteryThreshold.stepped(nil, up: false) == nil)
    }
}

@MainActor
@Suite("Limits preferences")
struct PreferencesActivityLimitsStoreTests {
    @Test("nothing saved reads as no limits")
    func empty() {
        #expect(PreferencesActivityLimitsStore(preferences: FakePreferences()).load() == ActivityLimits())
    }

    @Test("what is saved is read back, and a limit removed leaves no key")
    func roundTrip() {
        let preferences = FakePreferences()
        let store = PreferencesActivityLimitsStore(preferences: preferences)

        store.save(ActivityLimits(duration: .thirtyMinutes, batteryThreshold: 20))
        #expect(preferences.values == ["activityDurationSeconds": 1800, "batteryThresholdPercent": 20])
        #expect(store.load() == ActivityLimits(duration: .thirtyMinutes, batteryThreshold: 20))

        store.save(ActivityLimits(duration: nil, batteryThreshold: 20))
        #expect(preferences.values == ["batteryThresholdPercent": 20])
        #expect(store.load() == ActivityLimits(batteryThreshold: 20))
    }

    @Test("a value that is not one of the choices reads as no limit")
    func unknownValues() {
        let preferences = FakePreferences()
        preferences.values = ["activityDurationSeconds": 45, "batteryThresholdPercent": 97]
        #expect(PreferencesActivityLimitsStore(preferences: preferences).load() == ActivityLimits())
    }
}

@MainActor
@Suite("Expiry scheduler")
struct TaskExpirySchedulerTests {
    /// Waits for the calls, for at most five seconds.
    private func waitForCalls(_ recorder: CallRecorder, count: Int) async throws {
        for _ in 0..<500 where recorder.calls.count < count {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("calls the action after the delay")
    func fires() async throws {
        let scheduler = TaskExpiryScheduler()
        let recorder = CallRecorder()

        scheduler.schedule(after: .milliseconds(10)) { recorder.record("elapsed") }
        try await waitForCalls(recorder, count: 1)

        #expect(recorder.calls == ["elapsed"])
    }

    @Test("a new call drops the one still pending, and a cancelled one is never made")
    func replacesAndCancels() async throws {
        let scheduler = TaskExpiryScheduler()
        let recorder = CallRecorder()

        scheduler.schedule(after: .milliseconds(10)) { recorder.record("first") }
        scheduler.schedule(after: .milliseconds(10)) { recorder.record("second") }
        try await waitForCalls(recorder, count: 1)
        scheduler.schedule(after: .milliseconds(10)) { recorder.record("third") }
        scheduler.cancel()
        try await Task.sleep(for: .milliseconds(100))

        #expect(recorder.calls == ["second"])
    }
}
