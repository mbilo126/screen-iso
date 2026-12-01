import SwiftUI

struct ScreenSaverPickerView: View {
    static let idealSize = CGSize(width: 760, height: 430)
    static let minSize = CGSize(width: 380, height: 400)

    let model: AppModel

    private var picker: ScreenSaverPicker { model.saverPicker }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(Labels.saverPickerIntro)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                content
                footer
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { picker.load() }
        // The choice can also be made in System Settings while the window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            picker.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .failed(let error) = picker.selection {
            NoticeLine(kind: .error, text: error.message)
            Button("Riprova") { picker.load() }
        }
        if let error = picker.choiceError {
            NoticeLine(kind: .error, text: "\(error.message). \(Labels.saverPickerFallback(picker.settingsPane))")
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16
        ) {
            ForEach(picker.options) { option in
                ScreenSaverCard(model: model, option: option)
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Labels.saverPickerNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(picker.settingsPane.openButtonTitle) { picker.openSettings() }
                .controlSize(.small)
                .fixedSize()
        }
    }
}

private struct ScreenSaverCard: View {
    static let aspectRatio: CGFloat = 756.0 / 492.0
    static let cornerRadius: CGFloat = 10

    let model: AppModel
    let option: ScreenSaverOption

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var picker: ScreenSaverPicker { model.saverPicker }
    private var isSelected: Bool { picker.isSelected(option) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview
            HStack(spacing: 8) {
                Text(option.title)
                    .font(.headline)
                Spacer(minLength: 0)
                action
            }
            .frame(minHeight: 24)
            Text(option.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(option.title)
    }

    private var preview: some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)
            if let url = picker.previewURL(of: option) {
                LoopingVideo(url: url, plays: !reduceMotion)
                    .accessibilityHidden(true)
            } else {
                Text(Labels.saverPreviewMissing)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .strokeBorder(isSelected ? Color.accentColor : .secondary.opacity(0.3), lineWidth: isSelected ? 3 : 1)
        }
    }

    @ViewBuilder
    private var action: some View {
        if picker.applying == option.id {
            ProgressView()
                .controlSize(.small)
        } else if isSelected {
            Label(Labels.saverSelected, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(Color.accentColor)
        } else {
            Button(Labels.saverUse) {
                Task { await model.chooseScreenSaver(option) }
            }
            .disabled(model.isBusy || picker.selection == .loading)
            .accessibilityLabel("\(Labels.saverUse): \(option.title)")
        }
    }
}
