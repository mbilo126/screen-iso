import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private let menuBarIcon = MenuBarIcon()
    private var panelWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.launch()
        Task { await showPanel(waitingForIcon: true) }
    }

    // The app has no Dock icon: opening it again from Finder or Spotlight must still show something.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { await showPanel(waitingForIcon: false) }
        return false
    }

    /// Opening ScreenISO opens the panel under its menu bar icon, as a click on the icon does. The window is only for
    /// an icon that macOS does not draw: it is then the one way to the panel and to its button that brings the icon back.
    private func showPanel(waitingForIcon: Bool) async {
        // At launch the status item appears, and macOS draws it, a moment after the app has finished launching.
        let attempts = waitingForIcon ? 40 : 1
        for attempt in 1...attempts {
            // A click on the icon would close the panel that is already open.
            if let panel = menuBarIcon.openPanel {
                NSApp.activate()
                panel.makeKeyAndOrderFront(nil)
                AppLog.app.info("panel_brought_forward")
                return
            }
            if let button = menuBarIcon.visibleButton {
                await openPanel(from: button)
                return
            }
            if attempt < attempts {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        showPanelWindow()
    }

    /// SwiftUI places the panel under the icon only if the app is active at the click. macOS may grant the activation
    /// late or not at all, so it is waited for briefly, and a panel left off the screen is placed by hand.
    private func openPanel(from button: NSStatusBarButton) async {
        NSApp.activate()
        for _ in 0..<25 {
            if NSApp.isActive { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        button.performClick(nil)
        AppLog.app.info("panel_opened_from_icon active=\(NSApp.isActive)")
        try? await Task.sleep(for: .milliseconds(100))
        if let panel = menuBarIcon.openPanel {
            menuBarIcon.placePanel(panel, under: button)
        }
    }

    private func showPanelWindow() {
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
