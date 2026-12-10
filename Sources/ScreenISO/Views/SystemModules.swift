import ScreenISOCore
import SwiftUI

/// `Schermata di blocco` next to `Sistema`, with the system details below when they are open.
struct SystemModules: View {
    let model: AppModel
    let status: SystemStatus
    let isOpen: Bool
    let toggle: () -> Void

    private var lockReason: String? { model.lockBlockingReason(.loginWindow) }

    var body: some View {
        VStack(spacing: PanelMetrics.gap) {
            HStack(spacing: PanelMetrics.gap) {
                Button {
                    Task { await model.lock(.loginWindow) }
                } label: {
                    SmallModule {
                        RoundIcon(symbol: "lock.fill", style: .accent, size: 32)
                        ModuleLabels(title: Labels.lockScreenTitle)
                    }
                }
                .buttonStyle(ModuleButtonStyle())
                .disabled(lockReason != nil)
                .help(lockReason ?? "Blocca subito lo schermo")
                .accessibilityLabel(Labels.title(of: LockMode.loginWindow))
                Button(action: toggle) {
                    SmallModule {
                        summaryIcon
                        ModuleLabels(title: Labels.systemTitle, detail: Labels.detail(of: model.systemSummary))
                        DisclosureChevron(isOpen: isOpen)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(ModuleButtonStyle())
                .help(Labels.detail(of: model.systemSummary))
                .accessibilityValue(
                    "\(Labels.detail(of: model.systemSummary)), \(isOpen ? "aperto" : "chiuso")")
            }
            if isOpen {
                SystemDetails(model: model, status: status)
            }
        }
    }

    @ViewBuilder
    private var summaryIcon: some View {
        switch model.systemSummary {
        case .busy:
            ProgressView()
                .controlSize(.small)
                .frame(width: 32, height: 32)
        case .issues:
            RoundIcon(symbol: "exclamationmark", style: .warning, size: 32)
        case .updateAvailable:
            RoundIcon(symbol: "arrow.down", style: .accent, size: 32)
        case .allGood:
            RoundIcon(symbol: "checkmark", style: .good, size: 32)
        }
    }
}

private struct SystemDetails: View {
    let model: AppModel
    let status: SystemStatus

    private var updates: UpdateMonitor { model.updates }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.systemIssues) { issue in
                DetailRow(
                    icon: .warning, title: Labels.title(of: issue), detail: Labels.detail(of: issue)
                ) {
                    if let action = Labels.action(of: issue) {
                        Button(action) { perform(issue) }
                            .buttonStyle(PillButtonStyle())
                            .accessibilityLabel("\(action): \(Labels.title(of: issue))")
                    }
                }
                .help(Labels.help(of: issue))
            }
            if status.screenLockCompliant {
                DetailRow(icon: .good, title: "Password subito dopo il blocco") { EmptyView() }
            }
            sudoRule
            version
            DetailRow(icon: .symbol("doc.text"), title: "Registro di audit") {
                Button("Apri") { model.openAuditLog() }
                    .buttonStyle(PillButtonStyle())
            }
            separator
            assertions
            batteryThreshold
            separator
            Button {
                model.quit()
            } label: {
                DetailRow(icon: .symbol("power"), title: "Esci da ScreenISO") { EmptyView() }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
        .disabled(model.isBusy)
        .moduleBackground()
    }

    @ViewBuilder
    private var sudoRule: some View {
        if status.sudoRuleInstalled {
            DetailRow(icon: .good, title: "Regola sudoers") {
                Button("Rimuovi") {
                    Task { await model.removeSudoRule() }
                }
                .buttonStyle(PillButtonStyle())
            }
            .help(Labels.sudoRuleHelp)
        } else if !status.sleepDisabled {
            DetailRow(
                icon: .symbol("info.circle"), title: "Regola sudoers", detail: "Facoltativa, per il coperchio chiuso"
            ) {
                Button("Installa") {
                    Task { await model.installSudoRule() }
                }
                .buttonStyle(PillButtonStyle())
            }
            .help(Labels.sudoRuleHelp)
        }
    }

    private var version: some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailRow(
                icon: versionIcon, title: Labels.versionTitle(running: updates.runningVersion, state: updates.state),
                detail: Labels.versionDetail(running: updates.runningVersion, state: updates.state)
            ) {
                switch updates.state {
                case .available:
                    Button(Labels.updateButtonTitle) {
                        Task { await model.installUpdate() }
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                case .failed:
                    Button("Riprova") {
                        Task { await updates.check() }
                    }
                    .buttonStyle(PillButtonStyle())
                case .upToDate:
                    Button("Controlla") {
                        Task { await updates.check() }
                    }
                    .buttonStyle(PillButtonStyle())
                case .notManaged, .checking:
                    EmptyView()
                }
            }
            .help(versionHelp)
            if updates.availableVersion != nil {
                DetailNote(text: Labels.updateNotice)
            }
        }
    }

    private var versionIcon: DetailIcon {
        switch updates.state {
        case .checking: .progress
        case .notManaged: .symbol("info.circle")
        case .upToDate: .good
        case .available: .update
        case .failed: .warning
        }
    }

    private var versionHelp: String {
        switch updates.state {
        case .notManaged: Labels.updateNotManagedHelp
        case .failed(let error): error.message
        case .checking, .upToDate, .available: ""
        }
    }

    private var assertions: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("caffeinate")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ForEach(PowerAssertionKind.allCases, id: \.self) { kind in
                    Toggle(
                        kind.caffeinateFlag,
                        isOn: Binding(
                            get: { model.isAssertionActive(kind) },
                            set: { model.setAssertion(kind, active: $0) }
                        )
                    )
                    .toggleStyle(FlagToggleStyle())
                    .help(Labels.title(of: kind))
                    .accessibilityLabel(Labels.title(of: kind))
                    .accessibilityAddTraits(model.isAssertionActive(kind) ? [.isToggle, .isSelected] : .isToggle)
                }
            }
            .frame(height: 40)
            .padding(.leading, DetailMetrics.leading)
            .padding(.trailing, PanelMetrics.padding)
            DetailNote(text: Labels.assertionsNotice)
        }
    }

    /// Only on a Mac with a battery.
    @ViewBuilder
    private var batteryThreshold: some View {
        if model.controller.battery != nil {
            let threshold = model.controller.limits.batteryThreshold
            DetailRow(
                icon: .symbol("battery.25percent"), title: Labels.batteryTitle,
                detail: Labels.batteryDetail(
                    threshold: threshold, lastSwitchOff: model.controller.lastAutomaticSwitchOff)
            ) {
                HStack(spacing: 4) {
                    Button {
                        Task { await model.stepBatteryThreshold(up: false) }
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(threshold == nil)
                    .accessibilityLabel(Labels.batteryLower)
                    Text(Labels.batteryValue(threshold))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .frame(width: 34)
                    Button {
                        Task { await model.stepBatteryThreshold(up: true) }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(threshold == BatteryThreshold.allowed.last)
                    .accessibilityLabel(Labels.batteryRaise)
                }
                .buttonStyle(PillButtonStyle())
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Labels.batteryTitle)
                .accessibilityValue(Labels.batteryValue(threshold))
            }
            .help(Labels.batteryHelp)
        }
    }

    private var separator: some View {
        Divider()
            .padding(.horizontal, PanelMetrics.padding)
    }

    private func perform(_ issue: SystemIssue) {
        switch issue {
        case .menuBarIconHidden:
            Task { await model.showMenuBarIcon() }
        case .screenLockNotImmediate:
            model.openLockScreenSettings()
        case .lockFunctionUnavailable:
            break
        case .sleepDisabledWithoutRule:
            Task { await model.installSudoRule() }
        case .saversOutdated:
            Task { await model.updateScreenSaver() }
        }
    }
}

private enum DetailMetrics {
    static let leading: CGFloat = 20
}

private struct DetailNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, DetailMetrics.leading)
            .padding(.trailing, PanelMetrics.padding)
            .padding(.bottom, 8)
    }
}

private enum DetailIcon {
    case good
    case warning
    case update
    case progress
    case symbol(String)
}

private struct DetailRow<Trailing: View>: View {
    let icon: DetailIcon
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            iconView
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.leading, DetailMetrics.leading)
        .padding(.trailing, PanelMetrics.padding)
        .frame(minHeight: detail == nil ? 34 : 44)
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .good:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.white, .green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        case .update:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.white, Color.accentColor)
        case .progress:
            ProgressView()
                .controlSize(.mini)
        case .symbol(let name):
            Image(systemName: name)
                .foregroundStyle(.secondary)
        }
    }
}
