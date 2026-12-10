import ScreenISOCore
import SwiftUI

/// `Schermo acceso` and `Attivo da chiuso`, side by side and of the same size.
struct ActivityModules: View {
    let model: AppModel
    let status: SystemStatus

    var body: some View {
        HStack(spacing: PanelMetrics.gap) {
            Toggle(
                Labels.awakeTitle,
                isOn: Binding(get: { model.isAwakeActive }, set: { model.setAwake($0) })
            )
            .toggleStyle(
                ModuleToggleStyle(
                    symbol: "cup.and.saucer.fill",
                    detail: Labels.awakeDetail(active: model.controller.activeAssertions))
            )
            .help(Labels.awakeHelp)
            Toggle(
                Labels.lidTitle,
                isOn: Binding(
                    get: { sleepDisabled },
                    set: { value in Task { await model.setSleepDisabled(value) } }
                )
            )
            .toggleStyle(
                ModuleToggleStyle(
                    symbol: "laptopcomputer",
                    detail: Labels.lidDetail(sleepDisabled: sleepDisabled, ruleInstalled: status.sudoRuleInstalled))
            )
            .disabled(!status.sudoRuleInstalled)
            .help(status.sudoRuleInstalled ? Labels.sleepDisabledHelp : Labels.sudoRuleHelp)
        }
        .disabled(model.isBusy)
    }

    private var sleepDisabled: Bool { model.pendingSleepDisabled ?? status.sleepDisabled }
}

private struct ModuleToggleStyle: ToggleStyle {
    let symbol: String
    let detail: String

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                RoundIcon(symbol: symbol, style: configuration.isOn ? .on : .off, size: 42)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 0) {
                    configuration.label
                        .font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(PanelMetrics.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: PanelMetrics.largeModuleHeight)
            .moduleBackground()
        }
        .buttonStyle(ModuleButtonStyle())
        .accessibilityAddTraits(configuration.isOn ? [.isToggle, .isSelected] : .isToggle)
        .accessibilityValue(detail)
    }
}
