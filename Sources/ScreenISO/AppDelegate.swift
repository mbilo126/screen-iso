import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = AppModel()
    private var panelWindow: NSWindow?
    private var saverPickerWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openSaverPicker = { [weak self] in self?.showSaverPickerWindow() }
        model.launch()
        showPanelWindow()
    }

    // The app has no Dock icon: opening it again from Finder or Spotlight must still show something.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanelWindow()
        return false
    }

    func showPanelWindow() {
        let window = panelWindow ?? makePanelWindow()
        panelWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        AppLog.app.info("panel_window_shown")
    }

    func showSaverPickerWindow() {
        let window = saverPickerWindow ?? makeSaverPickerWindow()
        saverPickerWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        AppLog.app.info("saver_picker_shown")
    }

    // The videos would keep playing in a closed window: it is dropped, and built again when the picker is reopened.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === saverPickerWindow else { return }
        window.contentViewController = nil
        saverPickerWindow = nil
    }

    private func makeSaverPickerWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: ScreenSaverPickerView(model: model))
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = Labels.saverPickerWindowTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(ScreenSaverPickerView.idealSize)
        window.contentMinSize = ScreenSaverPickerView.minSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func makePanelWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: PanelView(model: model))
        // The panel is a ScrollView with no intrinsic height: left to SwiftUI, the window collapses to its title bar.
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "ScreenISO"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: PanelView.width, height: PanelView.idealHeight))
        window.contentMinSize = NSSize(width: PanelView.width, height: PanelView.minHeight)
        window.contentMaxSize = NSSize(width: PanelView.width, height: PanelView.maxHeight)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
