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

/// What the panel shows of the savers: which one is in use, the community catalog, and the outcome of choosing one.
/// A saver in use is identified by its bundle name: `ScreenISOSaver`, `ScreenISOClawd` or `ScreenISO-<id>`.
@MainActor
@Observable
final class ScreenSaverPicker {
    enum Selection: Equatable, Sendable {
        case loading
        /// The bundle name of the saver in use. Nil when macOS uses a saver that is not one of ScreenISO.
        case loaded(String?)
        case failed(DisplayedError)
    }

    enum Community: Equatable, Sendable {
        case idle
        case loading
        /// Newest first.
        case loaded([CommunitySaver])
        case failed(DisplayedError)
    }

    /// The catalog changes at every merge in the community repository: past this age it is read again.
    static let catalogMaxAge: TimeInterval = 3_600
    /// A saver published this recently, and not installed, is marked as new.
    static let newPeriod: TimeInterval = 7 * 86_400

    let options: [ScreenSaverOption]
    private(set) var selection = Selection.loading
    private(set) var applying: String?
    private(set) var choiceError: DisplayedError?
    private(set) var community = Community.idle
    /// The community savers in the Screen Savers folder, by id.
    private(set) var installedCommunity: [String: InstalledCommunitySaver] = [:]
    /// Local preview videos of the community savers, by id.
    private(set) var communityPreviews: [String: URL] = [:]

    @ObservationIgnored private let installer: ScreenSaverInstaller
    @ObservationIgnored private let selector: any ScreenSaverSelecting
    @ObservationIgnored private let communityInstaller: CommunitySaverInstaller
    @ObservationIgnored private let catalogFetcher: any HTTPFetching
    @ObservationIgnored private let catalogURL: String
    @ObservationIgnored private let previews: CommunityPreviewCache
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var catalogReadAt: Date?

    init(
        options: [ScreenSaverOption] = ScreenSaverCatalog.options,
        installer: ScreenSaverInstaller = ScreenSaverInstaller(),
        selector: any ScreenSaverSelecting = WallpaperStoreSelector(),
        communityInstaller: CommunitySaverInstaller = CommunitySaverInstaller(),
        catalogFetcher: any HTTPFetching = URLSessionFetcher(),
        catalogURL: String = CommunityCatalog.configuredURL(),
        previews: CommunityPreviewCache = CommunityPreviewCache(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.options = options
        self.installer = installer
        self.selector = selector
        self.communityInstaller = communityInstaller
        self.catalogFetcher = catalogFetcher
        self.catalogURL = catalogURL
        self.previews = previews
        self.now = now
    }

    var settingsPane: ScreenSaverSettingsPane { installer.pane }

    func isSelected(_ option: ScreenSaverOption) -> Bool {
        selection == .loaded(option.id)
    }

    func isSelected(_ saver: CommunitySaver) -> Bool {
        selection == .loaded(saver.bundleName)
    }

    func previewURL(of option: ScreenSaverOption) -> URL? {
        installer.bundle.url(forResource: option.id, withExtension: "mp4", subdirectory: "Previews")
    }

    /// The community saver in use, as installed: known without the catalog, which may not be loaded.
    var selectedCommunity: InstalledCommunitySaver? {
        guard case .loaded(let name?) = selection, let id = CommunitySaver.id(ofBundleNamed: name) else { return nil }
        return installedCommunity[id]
    }

    func catalogEntry(id: String) -> CommunitySaver? {
        guard case .loaded(let savers) = community else { return nil }
        return savers.first { $0.id == id }
    }

    func isNew(_ saver: CommunitySaver) -> Bool {
        !isInstalled(saver) && now().timeIntervalSince(saver.publishedAt) < Self.newPeriod
    }

    func isInstalled(_ saver: CommunitySaver) -> Bool {
        installedCommunity[saver.id] != nil
    }

    /// True when the catalog has a newer version than the installed one.
    func hasUpdate(_ saver: CommunitySaver) -> Bool {
        guard let installed = installedCommunity[saver.id] else { return false }
        guard let installedVersion = SemanticVersion(installed.version), let published = saver.semanticVersion else {
            return installed.version != saver.version
        }
        return installedVersion < published
    }

    func load() {
        guard applying == nil else { return }
        do {
            let selected = try selector.selected()
            try readInstalledCommunity()
            selection = .loaded(selected.flatMap(bundleNameInUse))
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("saver_selection_read_failed code=\(failure.code, privacy: .public)")
            selection = .failed(failure)
        }
    }

    /// macOS keeps pointing to a saver that was removed: it is not in use until it is installed again.
    private func bundleNameInUse(_ selected: URL) -> String? {
        if let option = options.first(where: { installer.destination($0.id).path == selected.path }) {
            return installer.isInstalled(option.id) ? option.id : nil
        }
        let name = selected.deletingPathExtension().lastPathComponent
        guard let id = CommunitySaver.id(ofBundleNamed: name),
            communityInstaller.destination(of: id).path == selected.path, installedCommunity[id] != nil
        else {
            return nil
        }
        return name
    }

    private func readInstalledCommunity() throws {
        let installed = try communityInstaller.installedSavers()
        installedCommunity = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, $0) })
        for saver in installed where communityPreviews[saver.id] == nil {
            communityPreviews[saver.id] = previews.cachedURL(id: saver.id, version: saver.version)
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
        await apply(option.id) {
            if try !self.installer.isInstalledCopyCurrent() {
                try await self.installer.install()
            }
            return self.installer.destination(option.id)
        }
    }

    /// Downloads the saver when it is missing or older than the catalog, then selects it.
    func choose(_ saver: CommunitySaver) async {
        await apply(saver.bundleName) {
            if !self.isInstalled(saver) || self.hasUpdate(saver) {
                _ = try await self.communityInstaller.install(saver)
                try self.readInstalledCommunity()
            }
            return self.communityInstaller.destination(of: saver.id)
        }
    }

    /// `prepare` puts the bundle in place and returns it.
    private func apply(_ bundleName: String, prepare: () async throws -> URL) async {
        guard applying == nil else { return }
        applying = bundleName
        choiceError = nil
        defer { applying = nil }
        do {
            let bundle = try await prepare()
            try await selector.select(bundle)
            selection = .loaded(bundleName)
            // The host may still be alive with the previous saver, or the previous version of this one, loaded.
            try await installer.reloadHost()
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error(
                "saver_choice_failed saver=\(bundleName, privacy: .public) code=\(failure.code, privacy: .public)")
            choiceError = failure
        }
    }

    // MARK: - Community catalog

    /// For the choice being opened: a recent catalog is kept, a failed or an old one is read again.
    func loadCommunityIfStale() async {
        if case .loaded = community, let catalogReadAt, now().timeIntervalSince(catalogReadAt) < Self.catalogMaxAge {
            return
        }
        await loadCommunity()
    }

    func loadCommunity() async {
        guard community != .loading else { return }
        // A catalog already on screen stays there while it is read again.
        if case .loaded = community {} else { community = .loading }
        let savers: [CommunitySaver]
        do {
            guard let url = URL(string: catalogURL) else {
                throw ScreenISOError.communityCatalogUnrecognized(detail: catalogURL)
            }
            let data = try await catalogFetcher.data(from: url, limit: CommunityCatalog.sizeLimit)
            let catalog = try CommunityCatalog.decode(data, allowsLoopbackHTTP: CommunityCatalog.isLoopbackHTTP(url))
            savers = catalog.savers.sorted { $0.publishedAt > $1.publishedAt }
        } catch {
            let failure = DisplayedError(error)
            AppLog.app.error("community_catalog_failed code=\(failure.code, privacy: .public)")
            community = .failed(failure)
            return
        }
        community = .loaded(savers)
        catalogReadAt = now()
        AppLog.app.info("community_catalog_loaded count=\(savers.count)")
        await loadPreviews(of: savers)
    }

    /// One at a time: they are small, and the first cards fill in first. A missing preview leaves its card with
    /// "Anteprima non disponibile" and the saver can still be chosen.
    private func loadPreviews(of savers: [CommunitySaver]) async {
        for saver in savers {
            do {
                communityPreviews[saver.id] = try await previews.localURL(for: saver)
            } catch {
                AppLog.app.error(
                    "community_preview_failed id=\(saver.id, privacy: .public) code=\(ScreenISOError(error).code, privacy: .public)"
                )
            }
        }
    }
}
