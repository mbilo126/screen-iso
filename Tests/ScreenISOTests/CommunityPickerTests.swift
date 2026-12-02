import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

/// Answers with fixed bodies by URL and records what was asked.
final class StubFetcher: HTTPFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [URL: Data] = [:]
    private var requested: [URL] = []

    var requests: [URL] { lock.withLock { requested } }

    func set(_ data: Data, for url: URL) {
        lock.withLock { bodies[url] = data }
    }

    func data(from url: URL, limit: Int) async throws -> Data {
        try lock.withLock {
            requested.append(url)
            guard let body = bodies[url] else {
                throw ScreenISOError.downloadFailed(url: url.absoluteString, message: "HTTP 404")
            }
            return body
        }
    }
}

@Suite("Community savers in the picker")
@MainActor
struct CommunityPickerTests {
    typealias Sandbox = ScreenSaverInstallerTests.Sandbox
    typealias RecordingRunner = ScreenSaverInstallerTests.RecordingRunner
    typealias FakeSelector = ScreenSaverPickerTests.FakeSelector

    static let catalogURL = URL(string: CommunityCatalog.url)!
    static let start = Date(timeIntervalSince1970: 1_795_449_600)

    static func saver(_ id: String, version: String = "1.0.0", publishedDaysAgo: Double = 0) -> CommunitySaver {
        let published = start.addingTimeInterval(-publishedDaysAgo * 86_400)
        let base = "https://github.com/mbilo126/screeniso-savers/releases/download/\(id)-v\(version)"
        return CommunitySaver(
            id: id, name: "Saver \(id)", summary: "Prova.", author: .init(name: "Luca Rossi", github: "lrossi"),
            version: version, archiveURL: URL(string: "\(base)/ScreenISO-\(id).zip")!,
            archiveSHA256: String(repeating: "0", count: 64), previewURL: URL(string: "\(base)/\(id).mp4")!,
            posterTime: 1, publishedAt: published, updatedAt: published)
    }

    @MainActor
    final class Clock {
        var now = CommunityPickerTests.start
    }

    @MainActor
    struct Setup {
        let sandbox: Sandbox
        let fetcher = StubFetcher()
        let selector = FakeSelector()
        let runner = RecordingRunner()
        let clock = Clock()

        init() throws {
            sandbox = try Sandbox()
        }

        func picker() throws -> ScreenSaverPicker {
            ScreenSaverPicker(
                installer: sandbox.installer(try sandbox.fakeBundle(), runner: runner), selector: selector,
                communityInstaller: CommunitySaverInstaller(
                    folder: sandbox.folder, fetcher: fetcher, runner: runner,
                    temporaryRoot: sandbox.root.appendingPathComponent("tmp")),
                catalogFetcher: fetcher,
                previews: CommunityPreviewCache(
                    folder: sandbox.root.appendingPathComponent("Caches", isDirectory: true), fetcher: fetcher),
                now: { [clock] in clock.now })
        }

        func publish(_ savers: [CommunitySaver]) throws {
            fetcher.set(try CommunityCatalog(generatedAt: start, savers: savers).encoded(), for: catalogURL)
        }

        /// A community bundle in the Screen Savers folder, as the installer leaves it.
        func installed(_ id: String, version: String) throws -> URL {
            let bundle = sandbox.folder.appendingPathComponent("ScreenISO-\(id).saver", isDirectory: true)
            let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleName": "Installed \(id)", "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            return bundle
        }
    }

    @Test("the catalog is shown newest first and the previews are cached")
    func loads() async throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        let older = Self.saver("onde", publishedDaysAgo: 3)
        let newer = Self.saver("stelle", publishedDaysAgo: 1)
        try setup.publish([older, newer])
        setup.fetcher.set(Data("video".utf8), for: newer.previewURL)
        let picker = try setup.picker()

        await picker.loadCommunity()

        #expect(picker.community == .loaded([newer, older]))
        let cached = try #require(picker.communityPreviews["stelle"])
        #expect(try Data(contentsOf: cached) == Data("video".utf8))
        #expect(picker.communityPreviews["onde"] == nil)
    }

    @Test("a catalog that cannot be read is shown as a failure with its reason")
    func failure() async throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        let picker = try setup.picker()

        await picker.loadCommunity()
        guard case .failed(let error) = picker.community else {
            Issue.record("expected a failure, got \(picker.community)")
            return
        }
        #expect(error.code == "download_failed")

        setup.fetcher.set(Data("<html>".utf8), for: Self.catalogURL)
        await picker.loadCommunity()
        guard case .failed(let malformed) = picker.community else {
            Issue.record("expected a failure, got \(picker.community)")
            return
        }
        #expect(malformed.code == "community_catalog_unrecognized")
    }

    @Test("opening the choice again within an hour does not read the catalog again")
    func stale() async throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        try setup.publish([])
        let picker = try setup.picker()

        await picker.loadCommunityIfStale()
        setup.clock.now = Self.start.addingTimeInterval(ScreenSaverPicker.catalogMaxAge - 1)
        await picker.loadCommunityIfStale()
        #expect(setup.fetcher.requests == [Self.catalogURL])

        setup.clock.now = Self.start.addingTimeInterval(ScreenSaverPicker.catalogMaxAge + 1)
        await picker.loadCommunityIfStale()
        #expect(setup.fetcher.requests == [Self.catalogURL, Self.catalogURL])
    }

    @Test("an installed community saver in use is recognised without the catalog, by its own name")
    func selectionWithoutCatalog() throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        setup.selector.current = try setup.installed("onde", version: "1.0.0")
        let picker = try setup.picker()

        picker.load()

        #expect(picker.selection == .loaded("ScreenISO-onde"))
        #expect(
            picker.selectedCommunity == InstalledCommunitySaver(id: "onde", name: "Installed onde", version: "1.0.0"))
        #expect(picker.isSelected(Self.saver("onde")))
    }

    @Test("a removed community saver that macOS still points to is not in use")
    func removed() throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        setup.selector.current = setup.sandbox.folder.appendingPathComponent("ScreenISO-onde.saver")
        let picker = try setup.picker()

        picker.load()

        #expect(picker.selection == .loaded(nil))
    }

    @Test("an older installed version has an update; the same or a newer one does not")
    func updates() throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        _ = try setup.installed("onde", version: "1.0.0")
        _ = try setup.installed("stelle", version: "2.0.0")
        let picker = try setup.picker()
        picker.load()

        #expect(picker.hasUpdate(Self.saver("onde", version: "1.1.0")))
        #expect(!picker.hasUpdate(Self.saver("onde", version: "1.0.0")))
        #expect(!picker.hasUpdate(Self.saver("stelle", version: "1.9.9")))
        #expect(!picker.hasUpdate(Self.saver("nuovo")))
        #expect(!picker.isInstalled(Self.saver("nuovo")))
    }

    @Test("a saver published in the last week and not installed is new")
    func new() throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        _ = try setup.installed("onde", version: "1.0.0")
        let picker = try setup.picker()
        picker.load()

        #expect(picker.isNew(Self.saver("stelle", publishedDaysAgo: 6)))
        #expect(!picker.isNew(Self.saver("stelle", publishedDaysAgo: 8)))
        #expect(!picker.isNew(Self.saver("onde", publishedDaysAgo: 1)))
    }

    @Test("the author written in the bundle is shown with the saver in use")
    func authorInUse() throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        let bundle = try setup.installed("onde", version: "1.0.0")
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let info = [
            "CFBundleName": "Onde marine", "CFBundleShortVersionString": "1.0.0", "ScreenISOAuthorName": "Giulia Ferri",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        setup.selector.current = bundle
        let picker = try setup.picker()

        picker.load()

        let installed = try #require(picker.selectedCommunity)
        #expect(Labels.communityInUse(installed) == "Onde marine, di Giulia Ferri")
        #expect(Labels.communityInUse(InstalledCommunitySaver(id: "x", name: "Senza", version: "1.0.0")) == "Senza")
    }

    @Test("the action of a row says what a click does")
    func actions() {
        #expect(Labels.communityAction(installed: false, hasUpdate: false) == "Installa")
        #expect(Labels.communityAction(installed: true, hasUpdate: false) == "Usa")
        #expect(Labels.communityAction(installed: true, hasUpdate: true) == "Aggiorna")
        #expect(Labels.communityMeta(Self.saver("onde")) == "Luca Rossi · 1.0.0")
    }

    @Test("choosing an installed, current saver selects it without downloading anything")
    func chooseInstalled() async throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        let bundle = try setup.installed("onde", version: "1.0.0")
        let picker = try setup.picker()
        picker.load()

        await picker.choose(Self.saver("onde"))

        #expect(setup.selector.selections == [URL(fileURLWithPath: bundle.path)])
        #expect(picker.selection == .loaded("ScreenISO-onde"))
        #expect(picker.choiceError == nil)
        #expect(setup.fetcher.requests.isEmpty)
        #expect(await setup.runner.commands == [["/usr/bin/pkill"] + ScreenSaverInstaller.hostReloadArguments()])
    }

    @Test("a saver that cannot be downloaded is not selected and the reason is shown")
    func chooseDownloadFailure() async throws {
        let setup = try Setup()
        defer { setup.sandbox.cleanUp() }
        _ = try setup.installed("onde", version: "1.0.0")
        let newer = Self.saver("onde", version: "1.1.0")
        let picker = try setup.picker()
        picker.load()

        await picker.choose(newer)

        #expect(setup.fetcher.requests == [newer.archiveURL])
        #expect(setup.selector.selections.isEmpty)
        #expect(picker.choiceError?.code == "download_failed")
        #expect(picker.applying == nil)
    }
}

@Suite("Claude Code skill in the app")
@MainActor
struct ClaudeSkillSetupTests {
    typealias Sandbox = ScreenSaverInstallerTests.Sandbox

    static func setup(_ sandbox: Sandbox, skill: Bool = true, claudeCode: Bool = true) throws -> ClaudeSkillSetup {
        let bundle = try sandbox.fakeBundle()
        if skill {
            let folder = bundle.bundleURL.appendingPathComponent(
                "Contents/Resources/ClaudeSkill/screeniso-salvaschermo", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("skill".utf8).write(to: folder.appendingPathComponent("SKILL.md"))
        }
        let claudeFolder = sandbox.root.appendingPathComponent(".claude", isDirectory: true)
        if claudeCode {
            try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        }
        return ClaudeSkillSetup(bundle: bundle, claudeFolder: claudeFolder)
    }

    static func model(_ setup: ClaudeSkillSetup) -> AppModel {
        AppModel(
            controller: ActivityController(
                powerAssertions: AppModelAwakeTests.HeldAssertions(), lidSleep: AppModelAwakeTests.IdleLid(),
                lockPolicy: AppModelAwakeTests.ImmediatePolicy(), screenLock: AppModelAwakeTests.UnusedLock(),
                lockEvents: AppModelAwakeTests.NoEvents(), auditLog: AppModelAwakeTests.DiscardedAudit()),
            claudeSkillSetup: setup)
    }

    @Test("an app bundle without the skill fails with skill_resource_missing")
    func missingResource() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let setup = try Self.setup(sandbox, skill: false)
        #expect(throws: AppError.skillResourceMissing(name: "ClaudeSkill/screeniso-salvaschermo")) {
            try setup.installer()
        }
        let model = Self.model(setup)
        model.refreshClaudeSkill()
        #expect(
            model.claudeSkill
                == .failed(
                    DisplayedError(
                        AppError.skillResourceMissing(
                            name: "ClaudeSkill/screeniso-salvaschermo"))))
    }

    @Test("at launch a skill never installed stays absent")
    func launchLeavesItAbsent() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let setup = try Self.setup(sandbox)
        let model = Self.model(setup)

        model.syncClaudeSkill()

        #expect(model.claudeSkill == .ready(.notInstalled))
        #expect(!FileManager.default.fileExists(atPath: try setup.installer().destination.path))
    }

    @Test("at launch an installed skill follows the version of the app")
    func launchUpdatesIt() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let setup = try Self.setup(sandbox)
        let installer = try setup.installer()
        try installer.install()
        try Data("old skill".utf8).write(to: installer.destination.appendingPathComponent("SKILL.md"))
        let model = Self.model(setup)

        model.syncClaudeSkill()

        #expect(model.claudeSkill == .ready(.installed))
        #expect(try Data(contentsOf: installer.destination.appendingPathComponent("SKILL.md")) == Data("skill".utf8))
    }

    @Test("without Claude Code the panel says so and offers nothing")
    func claudeCodeMissing() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let model = Self.model(try Self.setup(sandbox, claudeCode: false))

        model.syncClaudeSkill()

        #expect(model.claudeSkill == .ready(.claudeCodeMissing))
        #expect(Labels.claudeSkillAction(.claudeCodeMissing) == nil)
        #expect(Labels.claudeSkillAction(.installed) == "Rimuovi")
        #expect(Labels.claudeSkillAction(.notInstalled) == "Installa")
    }
}
