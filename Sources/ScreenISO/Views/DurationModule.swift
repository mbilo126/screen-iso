import ScreenISOCore
import SwiftUI

/// How long the activities stay on. One duration at a time: a click on the chosen one goes back to no limit.
struct DurationModule: View {
    let model: AppModel

    private var controller: ActivityController { model.controller }

    var body: some View {
        SmallModule {
            RoundIcon(symbol: "timer", style: controller.expiresAt == nil ? .off : .accent, size: 32)
            ModuleLabels(title: Labels.durationTitle, detail: detail)
            HStack(spacing: 4) {
                ForEach(ActivityDuration.allCases, id: \.self) { duration in
                    let isChosen = controller.limits.duration == duration
                    Button(Labels.title(of: duration)) {
                        Task { await model.setDuration(isChosen ? nil : duration) }
                    }
                    .buttonStyle(PillButtonStyle(prominent: isChosen))
                    .accessibilityLabel(Labels.spokenTitle(of: duration))
                    .accessibilityAddTraits(isChosen ? [.isToggle, .isSelected] : .isToggle)
                }
            }
        }
        .disabled(model.isBusy)
        .help(Labels.durationHelp)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Labels.durationTitle)
        .accessibilityValue(detail)
    }

    private var detail: String {
        Labels.durationDetail(
            duration: controller.limits.duration, expiresAt: controller.expiresAt,
            lastSwitchOff: controller.lastAutomaticSwitchOff)
    }
}
