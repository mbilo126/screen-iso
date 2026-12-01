import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var panelWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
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

    private func makePanelWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: PanelView.idealHeight),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        let panel = PanelView(model: model) { [weak window] height in
            window?.setContentHeightKeepingTop(height)
        }
        let hosting = NSHostingController(rootView: panel.background(WindowMaterial().ignoresSafeArea()))
        // The panel is a ScrollView with no intrinsic height: left to SwiftUI, the window collapses to its title bar.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.title = "ScreenISO"
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setContentSize(NSSize(width: PanelView.width, height: PanelView.idealHeight))
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

extension NSWindow {
    /// `height` is the one of the panel, below the title bar that covers the content view.
    fileprivate func setContentHeightKeepingTop(_ height: CGFloat) {
        let titleBarHeight = frame.height - contentLayoutRect.height
        let newHeight = height + titleBarHeight
        guard abs(newHeight - frame.height) > 0.5 else { return }
        setFrame(
            NSRect(x: frame.minX, y: frame.maxY - newHeight, width: frame.width, height: newHeight), display: true)
    }
}
