import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("Durata e batteria")
@MainActor
struct AppModelLimitsTests {
    let battery = AppModelAwakeTests.Battery()

    private func model() -> AppModel {
        AppModel(controller: AppModelAwakeTests.controller(battery: battery))
    }

    @Test("choosing a duration and choosing it again goes back to no limit")
    func duration() async {
        let model = model()
        #expect(model.controller.limits.duration == nil)

        await model.setDuration(.thirtyMinutes)
        #expect(model.controller.limits.duration == .thirtyMinutes)
        #expect(model.controller.expiresAt == nil)

        model.setAwake(true)
        #expect(model.controller.expiresAt != nil)

        await model.setDuration(nil)
        #expect(model.controller.limits.duration == nil)
        #expect(model.controller.expiresAt == nil)
        #expect(model.isAwakeActive)
    }

    @Test("the threshold goes up and down by steps, from none")
    func threshold() async {
        let model = model()
        #expect(model.controller.limits.batteryThreshold == nil)

        await model.stepBatteryThreshold(up: true)
        await model.stepBatteryThreshold(up: true)
        #expect(model.controller.limits.batteryThreshold == 10)

        await model.stepBatteryThreshold(up: false)
        await model.stepBatteryThreshold(up: false)
        await model.stepBatteryThreshold(up: false)
        #expect(model.controller.limits.batteryThreshold == nil)
    }

    @Test("a threshold raised to the charge switches Schermo acceso off")
    func thresholdReached() async {
        battery.state = BatteryState(percentage: 10, isOnBattery: true)
        let model = model()
        model.setAwake(true)

        await model.stepBatteryThreshold(up: true)
        #expect(model.isAwakeActive)

        await model.stepBatteryThreshold(up: true)
        #expect(!model.isAwakeActive)
        #expect(model.controller.lastAutomaticSwitchOff?.trigger == .batteryLow)
        #expect(model.displayedError == nil)
    }
}

@Suite("Labels of the limits")
struct LimitLabelsTests {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)
    static let time = date.formatted(date: .omitted, time: .shortened)

    @Test("the durations are short on the buttons and spelled out for VoiceOver")
    func durations() {
        #expect(ActivityDuration.allCases.map(Labels.title(of:)) == ["10m", "30m", "1h", "2h"])
        #expect(
            ActivityDuration.allCases.map(Labels.spokenTitle(of:)) == ["10 minuti", "30 minuti", "1 ora", "2 ore"])
    }

    @Test("Durata says whether there is a limit, until when, and when it switched the activities off")
    func durationDetail() {
        let elapsed = AutomaticSwitchOff(trigger: .durationElapsed, at: Self.date, batteryPercentage: nil)
        let battery = AutomaticSwitchOff(trigger: .batteryLow, at: Self.date, batteryPercentage: 20)

        #expect(Labels.durationDetail(duration: nil, expiresAt: nil, lastSwitchOff: nil) == "Senza limite")
        #expect(Labels.durationDetail(duration: .oneHour, expiresAt: nil, lastSwitchOff: nil) == "Dall'accensione")
        #expect(
            Labels.durationDetail(duration: .oneHour, expiresAt: Self.date, lastSwitchOff: nil)
                == "Fino alle \(Self.time)")
        #expect(
            Labels.durationDetail(duration: .oneHour, expiresAt: nil, lastSwitchOff: elapsed)
                == "Spente alle \(Self.time)")
        #expect(Labels.durationDetail(duration: .oneHour, expiresAt: nil, lastSwitchOff: battery) == "Dall'accensione")
    }

    @Test("Batteria scarica says the threshold, and when it switched the activities off")
    func batteryDetail() {
        let elapsed = AutomaticSwitchOff(trigger: .durationElapsed, at: Self.date, batteryPercentage: nil)
        let battery = AutomaticSwitchOff(trigger: .batteryLow, at: Self.date, batteryPercentage: 19)

        #expect(Labels.batteryValue(nil) == "Mai")
        #expect(Labels.batteryValue(20) == "20%")
        #expect(Labels.batteryDetail(threshold: nil, lastSwitchOff: nil) == "Non spegne le attività")
        #expect(Labels.batteryDetail(threshold: 20, lastSwitchOff: nil) == "Spegne le attività al 20%")
        #expect(Labels.batteryDetail(threshold: 20, lastSwitchOff: elapsed) == "Spegne le attività al 20%")
        #expect(Labels.batteryDetail(threshold: 20, lastSwitchOff: battery) == "Spente alle \(Self.time), al 19%")
    }
}
