import Foundation

/// How long the activities stay on. The raw value is in seconds.
public enum ActivityDuration: Int, CaseIterable, Codable, Sendable {
    case tenMinutes = 600
    case thirtyMinutes = 1800
    case oneHour = 3600
    case twoHours = 7200

    public var seconds: Int { rawValue }
}

/// The battery charge, in percent, at which the activities are switched off.
public enum BatteryThreshold {
    public static let allowed = Array(stride(from: 5, through: 50, by: 5))

    /// The next allowed value above or below. Nil stands for no threshold, which comes before the lowest one.
    public static func stepped(_ threshold: Int?, up: Bool) -> Int? {
        guard let threshold, let index = allowed.firstIndex(of: threshold) else {
            return up ? allowed.first : nil
        }
        let next = index + (up ? 1 : -1)
        if next < 0 { return nil }
        return allowed[min(next, allowed.count - 1)]
    }
}

/// The two limits after which the activities are switched off without a click. Nil means no limit.
public struct ActivityLimits: Equatable, Sendable {
    public var duration: ActivityDuration?
    public var batteryThreshold: Int?

    public init(duration: ActivityDuration? = nil, batteryThreshold: Int? = nil) {
        self.duration = duration
        self.batteryThreshold = batteryThreshold
    }
}

/// What changed an activity. Written in the audit records as `trigger`.
public enum ActivityTrigger: String, Codable, Sendable {
    case user
    case durationElapsed = "duration_elapsed"
    case batteryLow = "battery_low"
}

/// The last time a limit switched the activities off.
public struct AutomaticSwitchOff: Equatable, Sendable {
    public var trigger: ActivityTrigger
    public var at: Date
    /// The charge that reached the threshold. Nil when the duration elapsed.
    public var batteryPercentage: Int?

    public init(trigger: ActivityTrigger, at: Date, batteryPercentage: Int? = nil) {
        self.trigger = trigger
        self.at = at
        self.batteryPercentage = batteryPercentage
    }
}

@MainActor
public protocol ActivityLimitsStoring: AnyObject {
    func load() -> ActivityLimits
    func save(_ limits: ActivityLimits)
}

/// The part of `UserDefaults` the limits need, so that a test keeps them in memory.
public protocol IntegerPreferences {
    /// 0 when the key is missing.
    func integer(forKey defaultName: String) -> Int
    func set(_ value: Int, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: IntegerPreferences {}

@MainActor
public final class PreferencesActivityLimitsStore: ActivityLimitsStoring {
    public static let durationKey = "activityDurationSeconds"
    public static let batteryThresholdKey = "batteryThresholdPercent"

    private let preferences: any IntegerPreferences

    public init(preferences: any IntegerPreferences = UserDefaults.standard) {
        self.preferences = preferences
    }

    /// A value that is not one of the choices of the panel, as after a downgrade, reads as no limit.
    public func load() -> ActivityLimits {
        let threshold = preferences.integer(forKey: Self.batteryThresholdKey)
        return ActivityLimits(
            duration: ActivityDuration(rawValue: preferences.integer(forKey: Self.durationKey)),
            batteryThreshold: BatteryThreshold.allowed.contains(threshold) ? threshold : nil)
    }

    public func save(_ limits: ActivityLimits) {
        set(limits.duration?.seconds, forKey: Self.durationKey)
        set(limits.batteryThreshold, forKey: Self.batteryThresholdKey)
    }

    private func set(_ value: Int?, forKey key: String) {
        if let value {
            preferences.set(value, forKey: key)
        } else {
            preferences.removeObject(forKey: key)
        }
    }
}

@MainActor
public protocol ExpiryScheduling: AnyObject {
    /// Calls `action` once, after `delay`. A call still pending is dropped.
    func schedule(after delay: Duration, _ action: @escaping @MainActor () async -> Void)
    func cancel()
}

@MainActor
public final class TaskExpiryScheduler: ExpiryScheduling {
    private var task: Task<Void, Never>?

    public init() {}

    public func schedule(after delay: Duration, _ action: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task {
            // The continuous clock keeps counting while the Mac sleeps: a deadline passed in the meantime fires at wake.
            do {
                try await Task.sleep(for: delay)
            } catch {
                // Only cancellation ends the wait early: the call was dropped.
                return
            }
            guard !Task.isCancelled else { return }
            await action()
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
    }
}
