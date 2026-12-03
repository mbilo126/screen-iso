import AppKit
import Foundation

protocol MenuBarPositionStoring {
    func set(_ value: Double, forKey defaultName: String)
}

extension UserDefaults: MenuBarPositionStoring {}

/// The icon in the menu bar. A new icon goes to the left of the others, and when the bar is full macOS stops
/// drawing the leftmost ones: on a Mac with a notch the icon of a freshly installed app can be invisible.
@MainActor
struct MenuBarIcon {
    /// AppKit reads the position only when it creates the status item, and SwiftUI names the item of the first
    /// `MenuBarExtra` `Item-0`. Checked on macOS 26.6: with this value the icon sits next to the system ones.
    nonisolated static let positionKey = "NSStatusItem Preferred Position Item-0"
    nonisolated static let positionNextToSystemIcons = 1.0
    nonisolated static let statusWindowClassName = "NSStatusBarWindow"
    /// The window SwiftUI opens under the icon is a generic `MenuBarExtraWindow<AnyView>`, with a mangled name.
    nonisolated static let panelWindowClassFragment = "MenuBarExtraWindow"

    var store: any MenuBarPositionStoring = UserDefaults.standard

    /// True when the icon exists but macOS is not drawing it. Without a status item there is nothing to report.
    var isHidden: Bool {
        guard let window = statusWindow else { return false }
        return !window.occlusionState.contains(.visible)
    }

    /// The button of the icon on the screen with the pointer, else on another screen, while macOS draws it there: every
    /// screen with a menu bar has its own copy. Nil before the status item exists and while it is hidden everywhere.
    var visibleButton: NSStatusBarButton? {
        let drawn = statusWindows.filter { $0.occlusionState.contains(.visible) }
        let pointer = NSEvent.mouseLocation
        let window = drawn.first { $0.screen?.frame.contains(pointer) == true } ?? drawn.first
        return window?.contentView.flatMap(Self.statusButton(in:))
    }

    /// The panel under the icon, while it is open.
    var openPanel: NSWindow? {
        NSApp.windows.first { $0.className.contains(Self.panelWindowClassFragment) && $0.isVisible }
    }

    /// SwiftUI places the panel under the icon only when the app is already active at the click, and leaves it below
    /// the screen otherwise. This puts a panel that is off every screen where SwiftUI would have put it.
    func placePanel(_ panel: NSWindow, under button: NSStatusBarButton) {
        guard panel.screen == nil, let icon = button.window, let screen = icon.screen else { return }
        panel.setFrameOrigin(
            Self.panelOrigin(panelSize: panel.frame.size, iconFrame: icon.frame, screenFrame: screen.visibleFrame))
        AppLog.app.info("panel_placed_under_icon")
    }

    /// Measured on macOS 26.6: the right edges line up and the panel starts 2 points below the icon. It stays within
    /// the screen when the icon is near its left edge.
    nonisolated static func panelOrigin(panelSize: NSSize, iconFrame: NSRect, screenFrame: NSRect) -> NSPoint {
        let x = max(min(iconFrame.maxX, screenFrame.maxX) - panelSize.width, screenFrame.minX)
        return NSPoint(x: x, y: iconFrame.minY - 2 - panelSize.height)
    }

    private var statusWindow: NSWindow? {
        statusWindows.first
    }

    private var statusWindows: [NSWindow] {
        NSApp.windows.filter { $0.className == Self.statusWindowClassName }
    }

    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = statusButton(in: subview) { return button }
        }
        return nil
    }

    /// Takes effect the next time the app starts.
    func savePositionNextToSystemIcons() {
        store.set(Self.positionNextToSystemIcons, forKey: Self.positionKey)
        AppLog.app.info("menu_bar_position_saved")
    }
}

/// Starts a second copy of the app. The caller quits the running one once the new copy is up.
@MainActor
struct AppRelauncher {
    var bundleURL: URL = Bundle.main.bundleURL

    func launchNewInstance() async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let url = bundleURL
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    continuation.resume(throwing: AppError.relaunchFailed(message: error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
        }
    }
}
