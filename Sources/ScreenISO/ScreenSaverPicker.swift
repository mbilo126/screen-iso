import Foundation
import Observation
import ScreenISOCore

struct ScreenSaverOption: Identifiable, Equatable, Sendable {
    /// Name of the `.saver` bundle and of its preview video.
    let id: String
    let title: String
    let summary: String
    /// Seconds into the preview video of the frame shown while it does not play.
    let posterTime: Double
}

enum ScreenSaverCatalog {
    static let options = [
        ScreenSaverOption(
            id: "ScreenISOSaver",
            title: "ScreenISO",
            summary:
                "Un intreccio di archi chiari che si scompone a onde arancioni, con l'ora e il messaggio di blocco.",
            posterTime: 2
        ),
        ScreenSaverOption(
            id: "ScreenISOClawd",
            title: "ScreenISO Clawd",
            summary:
                "Clawd rimbalza come il logo dei DVD attorno all'ora. Lavora o dorme secondo le sessioni di Claude Code.",
            posterTime: 6
        ),
    ]
}

/// What the panel shows of the savers: which one is in use, and the outcome of choosing another one.
@MainActor
@Observable
final class ScreenSaverPicker {
    enum Selection: Equatable, Sendable {
        case loading
        /// The identifier of the option in use. Nil when macOS uses a saver that is not one of them.
        case loaded(String?)
        case failed(DisplayedError)
    }

    let options: [ScreenSaverOption]
    private(set) var selection = Selection.loading
    private(set) var applying: String?
    private(set) var choiceError: DisplayedError?

    @ObservationIgnored private let installer: ScreenSaverInstaller
    @ObservationIgnored private let selector: any ScreenSaverSelecting

    init(
        options: [ScreenSaverOption] = ScreenSaverCatalog.options,
        installer: ScreenSaverInstaller = ScreenSaverInstaller(),
        selector: any ScreenSaverSelecting = WallpaperStoreSelector()
    ) {
        self.options = options
        self.installer = installer
        self.selector = selector
    }

    var settingsPane: ScreenSaverSettingsPane { installer.pane }

    func isSelected(_ option: ScreenSaverOption) -> Bool {
        selection == .loaded(option.id)
    }

    func previewURL(of option: ScreenSaverOption) -> URL? {
        installer.bundle.url(forResource: option.id, withExtension: "mp4", subdirectory: "Previews")
    }

    func load() {
        guard applying == nil else { return }
        do {
            let selected = try selector.selected()
            // macOS keeps pointing to a saver that was removed: it is not in use until it is installed again.
            let option = options.first { installer.destination($0.id).path == selected?.path }
            selection = .loaded(option.flatMap { installer.isInstalled($0.id) ? $0.id : nil })
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("saver_selection_read_failed code=\(failure.code, privacy: .public)")
            selection = .failed(failure)
        }
    }

    func openSettings() {
        choiceError = nil
        do {
            try installer.openSettings()
        } catch {
            choiceError = DisplayedError(error)
        }
    }

    /// Installs the savers first when a copy is missing or old, so macOS never points at a bundle that is not there.
    func choose(_ option: ScreenSaverOption) async {
        guard applying == nil else { return }
        applying = option.id
        choiceError = nil
        defer { applying = nil }
        do {
            if try !installer.isInstalledCopyCurrent() {
                try await installer.install()
            }
            try await selector.select(installer.destination(option.id))
            selection = .loaded(option.id)
            // The host may still be alive with the previous saver loaded.
            try await installer.reloadHost()
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("saver_choice_failed code=\(failure.code, privacy: .public)")
            choiceError = failure
        }
    }
}
