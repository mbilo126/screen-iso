import AppKit
import ScreenISOCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 360
    static let idealHeight: CGFloat = 402
    /// Sistema open with nothing to fix fits, and so does the panel on the smallest MacBook screen.
    static let maxHeight: CGFloat = 780

    let model: AppModel
    /// For a window, which does not follow the height of its content by itself.
    var onHeightChange: ((CGFloat) -> Void)?
    @State private var contentHeight = PanelView.idealHeight

    var body: some View {
        ScrollView {
            PanelContent(model: model)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    contentHeight = height
                    onHeightChange?(min(height, Self.maxHeight))
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        // A ScrollView has no height of its own, and the menu bar window takes the smallest one it is offered: a fixed
        // height that follows the content neither collapses nor scrolls while the content fits on screen.
        .frame(width: Self.width, height: min(contentHeight, Self.maxHeight))
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in
            model.refreshMenuBarIcon()
        }
    }

    /// The menu bar window keeps its views between openings: what must be fresh at every opening is read again here.
    private func refresh() {
        model.saverPicker.load()
        Task { await model.refreshStatus() }
        Task { await model.updates.checkIfStale() }
        Task { await model.saverPicker.loadCommunityIfStale() }
    }
}

struct PanelContent: View {
    /// What opens in place. One at a time, so the panel stays within the screen.
    enum Section {
        case screenSaver
        case system
    }

    let model: AppModel
    @State var openSection: Section?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: PanelMetrics.gap) {
            if let error = model.displayedError {
                ErrorModule(text: error.message)
            }
            if let status = model.status {
                if let error = model.statusError {
                    StatusErrorModule(error: error, retry: refresh)
                }
                ActivityModules(model: model, status: status)
                ScreenSaverModule(model: model, status: status, isOpen: openSection == .screenSaver) {
                    toggle(.screenSaver)
                }
                DurationModule(model: model)
                SystemModules(model: model, status: status, isOpen: openSection == .system) {
                    toggle(.system)
                }
            } else if let error = model.statusError {
                StatusErrorModule(error: error, retry: refresh, quit: model.quit)
            } else {
                LoadingModules()
            }
        }
        .padding(PanelMetrics.padding)
        .environment(\.isPanelBusy, model.isBusy)
    }

    private func toggle(_ section: Section) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            openSection = openSection == section ? nil : section
        }
    }

    private func refresh() {
        Task { await model.refreshStatus() }
    }
}

private struct LoadingModules: View {
    var body: some View {
        VStack(spacing: PanelMetrics.gap) {
            pair(height: PanelMetrics.largeModuleHeight)
            placeholder(height: PanelMetrics.heroHeight)
            placeholder(height: PanelMetrics.smallModuleHeight)
            pair(height: PanelMetrics.smallModuleHeight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lettura dello stato del sistema")
    }

    private func pair(height: CGFloat) -> some View {
        HStack(spacing: PanelMetrics.gap) {
            placeholder(height: height)
            placeholder(height: height)
        }
    }

    private func placeholder(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: PanelMetrics.moduleRadius, style: .continuous)
            .fill(PanelColor.control)
            .frame(height: height)
    }
}

private struct ErrorModule: View {
    let text: String

    var body: some View {
        NoticeLine(kind: .error, text: text)
            .padding(PanelMetrics.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .moduleBackground()
    }
}

private struct StatusErrorModule: View {
    let error: DisplayedError
    let retry: () -> Void
    /// Only when there is nothing else to quit from.
    var quit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoticeLine(kind: .error, text: "Lettura dello stato non riuscita. \(error.message)")
            HStack {
                Button("Riprova", action: retry)
                Spacer(minLength: 0)
                if let quit {
                    Button("Esci da ScreenISO", action: quit)
                }
            }
            .buttonStyle(PillButtonStyle())
        }
        .padding(PanelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .moduleBackground()
    }
}
