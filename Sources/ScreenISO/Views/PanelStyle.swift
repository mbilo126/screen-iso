import AppKit
import SwiftUI

enum PanelMetrics {
    static let padding: CGFloat = 12
    static let gap: CGFloat = 10
    static let moduleRadius: CGFloat = 18
    static let thumbnailRadius: CGFloat = 10
    static let largeModuleHeight: CGFloat = 108
    static let smallModuleHeight: CGFloat = 54
    static let heroHeight: CGFloat = 132
}

enum PanelColor {
    static let module = adaptive(light: .white.withAlphaComponent(0.72), dark: .white.withAlphaComponent(0.08))
    static let control = adaptive(light: .black.withAlphaComponent(0.08), dark: .white.withAlphaComponent(0.15))
    /// The keyhole of the logo: it marks only what keeps the Mac awake.
    static let awake = Color(red: 1, green: 0.84, blue: 0.04)
    static let onAwake = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let previewBorder = Color.secondary.opacity(0.3)
    /// The selected segment of a segmented control, raised over its track.
    static let selectedSegment = adaptive(light: .white, dark: .white.withAlphaComponent(0.2))

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            })
    }
}

// Spelled out because the `@Entry` macro needs Xcode.
private struct PanelBusyKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// An operation disables the controls for a moment: they stay as they are instead of flashing.
    var isPanelBusy: Bool {
        get { self[PanelBusyKey.self] }
        set { self[PanelBusyKey.self] = newValue }
    }
}

extension View {
    func moduleBackground() -> some View {
        background(PanelColor.module, in: RoundedRectangle(cornerRadius: PanelMetrics.moduleRadius, style: .continuous))
    }
}

/// The round symbol of a module.
struct RoundIcon: View {
    enum Style {
        case on
        case off
        case accent
        case good
        case warning
    }

    let symbol: String
    let style: Style
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background(background, in: Circle())
            .accessibilityHidden(true)
    }

    private var foreground: Color {
        switch style {
        case .on, .warning: PanelColor.onAwake
        case .off: .primary
        case .accent, .good: .white
        }
    }

    private var background: Color {
        switch style {
        case .on: PanelColor.awake
        case .off: PanelColor.control
        case .accent: .accentColor
        case .good: .green
        case .warning: .yellow
        }
    }
}

struct DisclosureChevron: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .accessibilityHidden(true)
    }
}

/// Title and detail, as in every module.
struct ModuleLabels: View {
    let title: String
    var detail: String?
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.body.weight(emphasized ? .bold : .medium))
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A module one row high: `Schermata di blocco`, `Sistema` and `Durata`.
struct SmallModule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 9) {
            content
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: PanelMetrics.smallModuleHeight)
        .moduleBackground()
    }
}

/// A whole module that reacts to the pointer as a button.
struct ModuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isPanelBusy) private var isBusy
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: PanelMetrics.moduleRadius, style: .continuous))
            .brightness(isHovering && isEnabled ? 0.03 : 0)
            .opacity(isEnabled || isBusy ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .onHover { isHovering = $0 }
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isPanelBusy) private var isBusy

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(prominent ? Color.accentColor : PanelColor.control, in: Capsule())
            .opacity(isEnabled || isBusy ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

/// One `caffeinate` option.
struct FlagToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(configuration.isOn ? PanelColor.onAwake : Color.primary)
                .frame(width: 32, height: 22)
                .background(configuration.isOn ? PanelColor.awake : PanelColor.control, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The translucent background of the panel when it is in a window: in the menu bar macOS provides its own.
struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
