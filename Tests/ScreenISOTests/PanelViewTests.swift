import ScreenISOCore
import SwiftUI
import Testing

@testable import ScreenISO

@Suite("Panel")
@MainActor
struct PanelViewTests {
    @Test("the panel keeps its size when the menu bar window offers none")
    func doesNotCollapse() {
        let hosting = NSHostingController(rootView: PanelView(model: AppModel()))

        let size = hosting.sizeThatFits(in: .zero)

        #expect(size.width == PanelView.width)
        #expect(size.height >= PanelView.idealHeight)
    }

    struct TouchID: BiometryChecking {
        func isTouchIDAvailable() -> Bool { true }
    }

    @Test("with Sistema open and nothing to fix the panel fits without scrolling")
    func systemFits() async throws {
        // Reading the status looks for the menu bar icon among the windows of the app.
        _ = NSApplication.shared
        let sandbox = try ScreenSaverInstallerTests.Sandbox()
        defer { sandbox.cleanUp() }
        let sudoersRule = sandbox.root.appendingPathComponent("screeniso")
        try Data().write(to: sudoersRule)
        let battery = AppModelAwakeTests.Battery()
        battery.state = BatteryState(percentage: 80, isOnBattery: true)
        let controller = AppModelAwakeTests.controller(battery: battery)
        let reader = SystemStatusReader(
            lockPolicy: AppModelAwakeTests.ImmediatePolicy(), lidSleep: AppModelAwakeTests.IdleLid(),
            screenLock: AppModelAwakeTests.UnusedLock(), biometry: TouchID(), screenSaverURLs: [],
            screenSaversFolder: sandbox.root.appendingPathComponent("Screen Savers", isDirectory: true),
            sudoersRuleURL: sudoersRule, wallpaperStoreURL: sandbox.root.appendingPathComponent("Index.plist"))
        let model = AppModel(controller: controller, statusReader: reader)
        await model.refreshStatus()
        await controller.startLimits()
        #expect(model.systemIssues.isEmpty)
        #expect(controller.battery != nil)

        let content = PanelContent(model: model, openSection: .system).frame(width: PanelView.width)
        let height = NSHostingView(rootView: content).fittingSize.height

        #expect(height > PanelView.idealHeight)
        #expect(height <= PanelView.maxHeight)
    }
}
