import ScreenISOCore
import SwiftUI

/// The module starts the screen saver wherever it is clicked; its arrow opens the choice below.
struct ScreenSaverModule: View {
    let model: AppModel
    let status: SystemStatus
    let isOpen: Bool
    let toggle: () -> Void

    @State private var isHovering = false

    private var picker: ScreenSaverPicker { model.saverPicker }
    private var blockingReason: String? { model.lockBlockingReason(.screenSaver) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                startButton
                chooseButton
                    .padding(10)
            }
            .background(.black)
            if isOpen {
                ScreenSaverChoice(model: model, status: status)
            }
        }
        .moduleBackground()
        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.moduleRadius, style: .continuous))
    }

    private var startButton: some View {
        Button {
            Task { await model.lock(.screenSaver) }
        } label: {
            SaverPreview(
                url: shownOption.flatMap { picker.previewURL(of: $0) }, posterTime: shownOption?.posterTime ?? 0,
                plays: isHovering
            )
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.3),
                        .init(color: .black.opacity(0.8), location: 0.72),
                        .init(color: .black.opacity(0.95), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { caption }
            .frame(height: PanelMetrics.heroHeight)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
        }
        .buttonStyle(ModuleButtonStyle())
        .disabled(blockingReason != nil)
        .help(blockingReason ?? "Avvia il salvaschermo")
        .accessibilityLabel("Avvia il salvaschermo")
        .accessibilityValue(detail)
    }

    private var caption: some View {
        HStack(spacing: 10) {
            heroSymbol("play.fill")
            VStack(alignment: .leading, spacing: 0) {
                Text(Labels.title(of: LockMode.screenSaver))
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .opacity(0.75)
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
        }
        .padding(10)
        .padding(.trailing, 42)
    }

    private var chooseButton: some View {
        Button(action: toggle) {
            DisclosureChevron(isOpen: isOpen)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.2), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(Labels.saverChooseHelp)
        .accessibilityLabel(Labels.saverChooseHelp)
        .accessibilityValue(isOpen ? "Aperto" : "Chiuso")
    }

    private func heroSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(.white.opacity(0.2), in: Circle())
            .accessibilityHidden(true)
    }

    /// With another saver in use there is nothing of it to show: the preview is the one of ScreenISO.
    private var shownOption: ScreenSaverOption? {
        picker.options.first(where: picker.isSelected) ?? picker.options.first
    }

    private var detail: String {
        guard status.screenSaverInstalled else { return Labels.saverNotInstalled }
        switch picker.selection {
        case .loading: return Labels.saverLoading
        case .loaded(nil): return Labels.saverOther
        case .loaded: return picker.options.first(where: picker.isSelected)?.title ?? Labels.saverOther
        case .failed: return Labels.saverUnreadable
        }
    }
}

private struct ScreenSaverChoice: View {
    let model: AppModel
    let status: SystemStatus

    private var picker: ScreenSaverPicker { model.saverPicker }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .failed(let error) = picker.selection {
                NoticeLine(kind: .error, text: error.message)
                Button("Riprova") { picker.load() }
                    .buttonStyle(PillButtonStyle())
            }
            if let error = picker.choiceError {
                NoticeLine(kind: .error, text: "\(error.message). \(Labels.saverPickerFallback(picker.settingsPane))")
            }
            if status.screenSaverInstalled && picker.selection == .loaded(nil) {
                NoticeLine(kind: .warning, text: Labels.saverNotSelectedNotice)
            }
            HStack(alignment: .top, spacing: PanelMetrics.gap) {
                ForEach(picker.options) { option in
                    ScreenSaverCard(model: model, option: option)
                }
            }
            HStack(alignment: .center, spacing: 8) {
                Text(Labels.saverPickerNotice)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Impostazioni") { picker.openSettings() }
                    .buttonStyle(PillButtonStyle())
                    .help(picker.settingsPane.openButtonTitle)
            }
        }
        .padding(PanelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ScreenSaverCard: View {
    static let aspectRatio: CGFloat = 756.0 / 492.0

    let model: AppModel
    let option: ScreenSaverOption

    @State private var isHovering = false

    private var picker: ScreenSaverPicker { model.saverPicker }
    private var isSelected: Bool { picker.isSelected(option) }

    var body: some View {
        Button {
            guard !isSelected else { return }
            Task { await model.chooseScreenSaver(option) }
        } label: {
            VStack(spacing: 6) {
                SaverPreview(url: picker.previewURL(of: option), posterTime: option.posterTime, plays: isHovering)
                    .aspectRatio(Self.aspectRatio, contentMode: .fit)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            isSelected ? Color.accentColor : PanelColor.previewBorder, lineWidth: isSelected ? 3 : 1)
                    }
                HStack(spacing: 6) {
                    Text(option.title)
                        .font(.body.weight(isSelected ? .medium : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    mark
                }
                .frame(height: 18)
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy || picker.selection == .loading)
        .help(option.summary)
        .accessibilityLabel(option.title)
        .accessibilityValue(isSelected ? Labels.saverSelected : "")
        .accessibilityHint(option.summary)
    }

    @ViewBuilder
    private var mark: some View {
        if picker.applying == option.id {
            ProgressView()
                .controlSize(.small)
        } else if isSelected {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accentColor)
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PanelMetrics.thumbnailRadius, style: .continuous)
    }
}
