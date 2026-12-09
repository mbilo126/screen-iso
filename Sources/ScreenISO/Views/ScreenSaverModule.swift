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
            SaverPreview(url: shownPreview.url, posterTime: shownPreview.posterTime, plays: isHovering)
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
    private var shownPreview: (url: URL?, posterTime: Double) {
        if let installed = picker.selectedCommunity {
            return (picker.communityPreviews[installed.id], picker.catalogEntry(id: installed.id)?.posterTime ?? 0)
        }
        let option = picker.options.first(where: picker.isSelected) ?? picker.options.first
        return (option.flatMap { picker.previewURL(of: $0) }, option?.posterTime ?? 0)
    }

    private var detail: String {
        if let installed = picker.selectedCommunity { return Labels.communityInUse(installed) }
        guard status.screenSaverInstalled || status.communitySaverInstalled else { return Labels.saverNotInstalled }
        switch picker.selection {
        case .loading: return Labels.saverLoading
        case .loaded(nil): return Labels.saverOther
        case .loaded: return picker.options.first(where: picker.isSelected)?.title ?? Labels.saverOther
        case .failed: return Labels.saverUnreadable
        }
    }
}

/// The two tabs of the choice: the savers bundled with the app and the community catalog.
enum SaverChoiceTab: Equatable, Sendable {
    case included
    case community
}

private struct ScreenSaverChoice: View {
    let model: AppModel
    let status: SystemStatus

    /// Nil until the user picks one: the choice opens on the tab of the saver in use.
    @State private var pickedTab: SaverChoiceTab?

    private var picker: ScreenSaverPicker { model.saverPicker }

    private var tab: SaverChoiceTab {
        pickedTab ?? (picker.selectedCommunity == nil ? .included : .community)
    }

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
            if (status.screenSaverInstalled || status.communitySaverInstalled) && picker.selection == .loaded(nil) {
                NoticeLine(kind: .warning, text: Labels.saverNotSelectedNotice)
            }
            SaverChoiceTabs(tab: Binding(get: { tab }, set: { pick($0) }), communityCount: communityCount)
            switch tab {
            case .included:
                includedSavers
            case .community:
                CreateYourOwnCard(model: model)
                CommunityList(model: model)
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
        // Read when the choice opens, so the tab shows how many there are before it is picked.
        .task { await picker.loadCommunityIfStale() }
    }

    private var communityCount: Int? {
        if case .loaded(let savers) = picker.community { savers.count } else { nil }
    }

    /// Every click on Community reads the catalog again, even when the tab is already open, past the hour it keeps.
    private func pick(_ value: SaverChoiceTab) {
        pickedTab = value
        if value == .community {
            Task { await picker.loadCommunity() }
        }
    }

    private var includedSavers: some View {
        HStack(alignment: .top, spacing: PanelMetrics.gap) {
            ForEach(picker.options) { option in
                SaverCard(
                    title: option.title, previewURL: picker.previewURL(of: option), posterTime: option.posterTime,
                    isSelected: picker.isSelected(option), isApplying: picker.applying == option.id,
                    help: option.summary
                ) {
                    Task { await model.chooseScreenSaver(option) }
                }
                .disabled(model.isBusy || picker.selection == .loading)
            }
        }
    }
}

/// Two segments in a track, as a macOS segmented control, with the size of the catalog on the second.
private struct SaverChoiceTabs: View {
    @Binding var tab: SaverChoiceTab
    let communityCount: Int?

    var body: some View {
        HStack(spacing: 2) {
            segment(.included, title: Labels.tabIncluded)
            segment(.community, title: Labels.tabCommunity, count: communityCount)
        }
        .padding(2)
        .background(PanelColor.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func segment(_ value: SaverChoiceTab, title: String, count: Int? = nil) -> some View {
        let isOn = tab == value
        return Button {
            tab = value
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.callout.weight(isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? .primary : .secondary)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(PanelColor.selectedSegment)
                        .shadow(color: .black.opacity(0.14), radius: 1, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// The skill that lets Claude Code create a saver in the community repository: installed only on request.
private struct CreateYourOwnCard: View {
    let model: AppModel

    var body: some View {
        switch model.claudeSkill {
        case .unknown:
            EmptyView()
        case .failed(let error):
            NoticeLine(kind: .error, text: error.message)
            Button("Riprova") { model.refreshClaudeSkill() }
                .buttonStyle(PillButtonStyle())
        case .ready(let state):
            HStack(spacing: 10) {
                Image(systemName: "sparkle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Labels.createYourOwnTitle)
                        .font(.body.weight(.medium))
                    Text(Labels.claudeSkillDetail(state))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let action = Labels.claudeSkillAction(state) {
                    Button(action) {
                        Task {
                            if state == .installed {
                                await model.removeClaudeSkill()
                            } else {
                                await model.installClaudeSkill()
                            }
                        }
                    }
                    .buttonStyle(PillButtonStyle(prominent: state != .installed))
                    .disabled(model.isBusy)
                    .accessibilityLabel("\(action): \(Labels.claudeSkillTitle)")
                }
            }
            .padding(10)
            .background(PanelColor.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .help(Labels.claudeSkillHelp)
        }
    }
}

/// The catalog as a list: preview, name, author and version, and on the right what a click does.
private struct CommunityList: View {
    let model: AppModel

    private var picker: ScreenSaverPicker { model.saverPicker }

    var body: some View {
        switch picker.community {
        case .idle, .loading:
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { _ in
                    CommunityRowPlaceholder()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Labels.communityLoading)
        case .failed(let error):
            NoticeLine(kind: .error, text: error.message)
            Button("Riprova") {
                Task { await picker.loadCommunity() }
            }
            .buttonStyle(PillButtonStyle())
        case .loaded(let savers) where savers.isEmpty:
            Text(Labels.communityEmpty)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .loaded(let savers):
            VStack(spacing: 0) {
                ForEach(Array(savers.enumerated()), id: \.element.id) { index, saver in
                    if index > 0 {
                        Divider()
                    }
                    CommunityRow(model: model, saver: saver)
                }
            }
        }
    }
}

private struct CommunityRow: View {
    static let thumbnailSize = CGSize(width: 80, height: 52)

    let model: AppModel
    let saver: CommunitySaver

    @State private var isHovering = false

    private var picker: ScreenSaverPicker { model.saverPicker }
    private var isSelected: Bool { picker.isSelected(saver) }
    private var hasUpdate: Bool { picker.hasUpdate(saver) }

    var body: some View {
        HStack(spacing: 10) {
            SaverPreview(
                url: picker.communityPreviews[saver.id], posterTime: saver.posterTime, plays: isHovering, compact: true
            )
            .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(PanelColor.previewBorder, lineWidth: 1) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(saver.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if picker.isNew(saver) {
                        Text(Labels.communityNew)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                    }
                }
                Text(Labels.communityMeta(saver))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .help(Labels.communityHelp(saver))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(saver.name)
        .accessibilityValue(Labels.communityMeta(saver))
    }

    @ViewBuilder
    private var action: some View {
        if picker.applying == saver.bundleName {
            ProgressView()
                .controlSize(.small)
        } else if isSelected && !hasUpdate {
            Label(Labels.saverSelected, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
        } else {
            let label = Labels.communityAction(installed: picker.isInstalled(saver), hasUpdate: hasUpdate)
            Button(label) {
                Task { await model.chooseCommunitySaver(saver) }
            }
            .buttonStyle(PillButtonStyle(prominent: hasUpdate))
            .disabled(model.isBusy || picker.selection == .loading)
            .help(Labels.communityActionHelp(installed: picker.isInstalled(saver), hasUpdate: hasUpdate))
            .accessibilityLabel("\(label): \(saver.name)")
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
    }
}

private struct CommunityRowPlaceholder: View {
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(PanelColor.control)
                .frame(width: CommunityRow.thumbnailSize.width, height: CommunityRow.thumbnailSize.height)
            VStack(alignment: .leading, spacing: 6) {
                bar(width: 110)
                bar(width: 70)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(PanelColor.control)
            .frame(width: width, height: 10)
    }
}

/// A bundled saver: its preview and its name. A click on the one in use does nothing.
private struct SaverCard: View {
    static let aspectRatio: CGFloat = 756.0 / 492.0

    let title: String
    let previewURL: URL?
    let posterTime: Double
    let isSelected: Bool
    let isApplying: Bool
    let help: String
    let choose: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button {
            guard !isSelected else { return }
            choose()
        } label: {
            VStack(spacing: 6) {
                SaverPreview(url: previewURL, posterTime: posterTime, plays: isHovering)
                    .aspectRatio(Self.aspectRatio, contentMode: .fit)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            isSelected ? Color.accentColor : PanelColor.previewBorder, lineWidth: isSelected ? 3 : 1)
                    }
                HStack(spacing: 6) {
                    Text(title)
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
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? Labels.saverSelected : "")
        .accessibilityHint(help)
    }

    @ViewBuilder
    private var mark: some View {
        if isApplying {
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
