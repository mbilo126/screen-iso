import Foundation
import IOKit.ps

public struct BatteryState: Equatable, Sendable {
    /// Charge of the internal battery, from 0 to 100.
    public var percentage: Int
    /// False while a power adapter feeds the Mac.
    public var isOnBattery: Bool

    public init(percentage: Int, isOnBattery: Bool) {
        self.percentage = percentage
        self.isOnBattery = isOnBattery
    }

    /// Reads the internal battery out of the IOKit power source descriptions. Nil when there is none, as on a desktop.
    public static func internalBattery(in descriptions: [[String: Any]]) -> BatteryState? {
        for description in descriptions {
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = description[kIOPSCurrentCapacityKey] as? Int,
                let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            let percentage = (Double(current) / Double(maximum) * 100).rounded()
            return BatteryState(
                percentage: min(max(Int(percentage), 0), 100),
                isOnBattery: description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }
}

@MainActor
public protocol BatteryMonitoring: AnyObject {
    /// Nil on a Mac without an internal battery.
    func currentState() throws -> BatteryState?
    /// Calls the handler whenever the charge or the power source changes. Replaces a handler already set.
    func startObserving(_ handler: @escaping @MainActor () async -> Void) throws
    func stopObserving()
}

/// Must outlive its observation: the run loop source holds it unretained.
@MainActor
public final class IOKitBatteryMonitor: BatteryMonitoring {
    private var source: CFRunLoopSource?
    private var handler: (@MainActor () async -> Void)?

    public init() {}

    public func currentState() throws -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else {
            throw ScreenISOError.powerSourceUnavailable(detail: "IOPSCopyPowerSourcesInfo returned nothing")
        }
        let descriptions = sources.compactMap { source in
            IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        }
        return BatteryState.internalBattery(in: descriptions)
    }

    public func startObserving(_ handler: @escaping @MainActor () async -> Void) throws {
        stopObserving()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<IOKitBatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            // The source is on the main run loop, so the callback is already on the main thread.
            MainActor.assumeIsolated { monitor.powerSourceChanged() }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else {
            throw ScreenISOError.powerSourceUnavailable(detail: "IOPSNotificationCreateRunLoopSource returned nothing")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.source = source
        self.handler = handler
    }

    public func stopObserving() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        source = nil
        handler = nil
    }

    private func powerSourceChanged() {
        guard let handler else { return }
        Task { await handler() }
    }
}
