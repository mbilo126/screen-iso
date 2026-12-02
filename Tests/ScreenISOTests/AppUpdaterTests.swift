import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("Semantic version")
struct SemanticVersionTests {
    @Test("versions compare by number, not as text")
    func ordering() throws {
        let older = try #require(SemanticVersion("0.9.10"))
        let newer = try #require(SemanticVersion("0.10.2"))
        #expect(older < newer)
        #expect(try #require(SemanticVersion("1.0.0")) > newer)
        #expect(SemanticVersion("0.1.2") == SemanticVersion("0.1.2"))
        #expect(newer.description == "0.10.2")
    }

    @Test(
        "anything but MAJOR.MINOR.PATCH is rejected",
        arguments: ["", "1.2", "1.2.3.4", "1.2.x", "v1.2.3", "1..3", "-1.2.3", "1.2.3-beta"]
    )
    func rejected(_ text: String) {
        #expect(SemanticVersion(text) == nil)
    }
}

@Suite("App updater")
struct AppUpdaterTests {
    typealias RecordingRunner = ScreenSaverInstallerTests.RecordingRunner

    struct FixedFeed: UpdateFeedFetching {
        var cask: String

        func fetchCask() async throws -> String { cask }
    }

    struct FailingFeed: UpdateFeedFetching {
        func fetchCask() async throws -> String {
            throw AppError.updateCheckFailed(message: "offline")
        }
    }

    static func cask(version: String) -> String {
        """
        cask "screeniso" do
          version "\(version)"
          sha256 "9dc728eb912dcd4df85e03b172140665f4c8d207444183cb4f6ccf3ef8cc67cc"

          url "https://github.com/mbilo126/screen-iso/releases/download/v#{version}/ScreenISO-#{version}.zip"
        end
        """
    }

    /// Answers each `brew` subcommand with its own output.
    struct BrewRunner: CommandRunning {
        var update = CommandOutput(exitCode: 0, stdout: "", stderr: "")
        var upgrade = CommandOutput(exitCode: 0, stdout: "", stderr: "")

        func run(_ executable: String, arguments: [String]) async throws -> CommandOutput {
            arguments.first == "update" ? update : upgrade
        }
    }

    static func updater(
        running: String = "0.1.2",
        published: String = "0.1.3",
        runner: any CommandRunning = RecordingRunner(),
        onDisk: String = "0.1.3"
    ) -> AppUpdater {
        AppUpdater(
            runningVersion: running,
            bundlePath: AppUpdater.installedAppPath,
            feed: FixedFeed(cask: cask(version: published)),
            runner: runner,
            fileExists: { _ in true },
            versionOnDisk: { onDisk }
        )
    }

    @Test("a newer version in the tap is offered")
    func newerVersion() async throws {
        #expect(try await Self.updater().availableUpdate() == SemanticVersion("0.1.3"))
    }

    @Test("the same or an older version is not offered", arguments: ["0.1.2", "0.1.1"])
    func nothingNewer(published: String) async throws {
        #expect(try await Self.updater(published: published).availableUpdate() == nil)
    }

    @Test("a cask without a readable version fails loud")
    func unreadableCask() async {
        var updater = Self.updater()
        updater.feed = FixedFeed(cask: "cask \"screeniso\" do\nend\n")

        await #expect(throws: AppError.updateCheckFailed(message: "il cask nel tap non ha una versione leggibile")) {
            try await updater.availableUpdate()
        }
    }

    @Test("a feed failure reaches the caller")
    func feedFailure() async {
        var updater = Self.updater()
        updater.feed = FailingFeed()

        await #expect(throws: AppError.updateCheckFailed(message: "offline")) {
            try await updater.availableUpdate()
        }
    }

    @Test("a running version that is not MAJOR.MINOR.PATCH fails before the network is used")
    func invalidRunningVersion() async {
        var updater = Self.updater(running: "")
        updater.feed = FailingFeed()

        await #expect(throws: AppError.updateCheckFailed(message: "versione in esecuzione non valida: ")) {
            try await updater.availableUpdate()
        }
    }

    @Test("the tap is refreshed before the cask is upgraded by its full name")
    func install() async throws {
        let runner = RecordingRunner()

        try await Self.updater(runner: runner).install()

        #expect(
            await runner.commands == [
                ["/opt/homebrew/bin/brew", "update"],
                ["/opt/homebrew/bin/brew", "upgrade", "--cask", "mbilo126/screeniso/screeniso"],
            ]
        )
    }

    @Test("another tap that cannot be fetched does not stop the update")
    func unrelatedTapFailure() async throws {
        let runner = BrewRunner(
            update: CommandOutput(exitCode: 1, stdout: "", stderr: "Error: Fetching other failed!\n"))

        try await Self.updater(runner: runner).install()
    }

    @Test("a failed refresh is reported when nothing newer was installed")
    func refreshFailure() async {
        let runner = BrewRunner(update: CommandOutput(exitCode: 1, stdout: "", stderr: "Error: no network\n"))

        await #expect(
            throws: AppError.updateInstallFailed(
                message: "brew ha lasciato installata la versione 0.1.2. Error: no network")
        ) {
            try await Self.updater(runner: runner, onDisk: "0.1.2").install()
        }
    }

    @Test("a brew failure carries the end of its error output")
    func brewFailure() async {
        let runner = BrewRunner(
            upgrade: CommandOutput(exitCode: 1, stdout: "", stderr: "Error: permission denied\n"))

        await #expect(throws: AppError.updateInstallFailed(message: "Error: permission denied")) {
            try await Self.updater(runner: runner).install()
        }
    }

    @Test("brew exiting with 0 without a newer version on disk is a failure")
    func nothingInstalled() async {
        await #expect(
            throws: AppError.updateInstallFailed(message: "brew ha lasciato installata la versione 0.1.2")
        ) {
            try await Self.updater(onDisk: "0.1.2").install()
        }
    }

    @Test("only the copy installed by Homebrew updates itself")
    func managedByHomebrew() {
        var updater = Self.updater()
        #expect(updater.isManagedByHomebrew)

        updater.fileExists = { $0 != AppUpdater.caskroomPath }
        #expect(!updater.isManagedByHomebrew)

        updater.fileExists = { $0 != AppUpdater.brewPath }
        #expect(!updater.isManagedByHomebrew)

        updater.fileExists = { _ in true }
        updater.bundlePath = "/Users/someone/screen-iso/build/ScreenISO.app"
        #expect(!updater.isManagedByHomebrew)
    }

    @Test("the installed version is read from the Info.plist on disk")
    func versionOnDisk() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenISOTests-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("ScreenISO.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer {
            do {
                try FileManager.default.removeItem(at: root)
            } catch {
                Issue.record(error, "Could not remove \(root.path)")
            }
        }

        #expect(throws: AppError.self) {
            try AppUpdater.readVersion(ofAppAt: app.path)
        }

        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "0.1.3"], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        #expect(try AppUpdater.readVersion(ofAppAt: app.path) == "0.1.3")
    }

}

@Suite("Update monitor")
@MainActor
struct UpdateMonitorTests {
    /// Publishes a version, or fails when there is none, and counts the requests.
    actor SwitchableFeed: UpdateFeedFetching {
        private(set) var requests = 0
        private var version: String?

        init(version: String?) {
            self.version = version
        }

        func publish(_ version: String?) {
            self.version = version
        }

        func fetchCask() async throws -> String {
            requests += 1
            guard let version else { throw AppError.updateCheckFailed(message: "offline") }
            return AppUpdaterTests.cask(version: version)
        }
    }

    @MainActor
    final class Clock {
        var date = Date(timeIntervalSince1970: 0)
    }

    static let offline = DisplayedError(AppError.updateCheckFailed(message: "offline"))

    static func monitor(feed: SwitchableFeed, clock: Clock = Clock()) -> UpdateMonitor {
        var updater = AppUpdaterTests.updater()
        updater.feed = feed
        return UpdateMonitor(updater: updater, now: { clock.date })
    }

    static func available(_ version: String) throws -> UpdateMonitor.State {
        .available(try #require(SemanticVersion(version)))
    }

    @Test("the panel knows the running version before the first check ends")
    func beforeFirstCheck() {
        let monitor = Self.monitor(feed: SwitchableFeed(version: "0.1.3"))
        #expect(monitor.runningVersion == "0.1.2")
        #expect(monitor.state == .checking)
        #expect(monitor.availableVersion == nil)
    }

    @Test("a newer version in the tap is available")
    func newer() async throws {
        let monitor = Self.monitor(feed: SwitchableFeed(version: "0.1.3"))
        await monitor.check()
        #expect(monitor.state == (try Self.available("0.1.3")))
        #expect(monitor.availableVersion == SemanticVersion("0.1.3"))
    }

    @Test("without a newer version the running one is the latest")
    func upToDate() async {
        let monitor = Self.monitor(feed: SwitchableFeed(version: "0.1.2"))
        await monitor.check()
        #expect(monitor.state == .upToDate)
    }

    @Test("a failed check is never shown as up to date, and the next one recovers")
    func failure() async {
        let feed = SwitchableFeed(version: "0.1.2")
        let monitor = Self.monitor(feed: feed)
        await monitor.check()
        await feed.publish(nil)
        await monitor.check()
        #expect(monitor.state == .failed(Self.offline))

        await feed.publish("0.1.2")
        await monitor.checkIfStale()
        #expect(monitor.state == .upToDate)
    }

    @Test("an update already found survives a failed check")
    func availableSurvivesFailure() async throws {
        let feed = SwitchableFeed(version: "0.1.3")
        let monitor = Self.monitor(feed: feed)
        await monitor.check()
        await feed.publish(nil)
        await monitor.check()
        #expect(monitor.state == (try Self.available("0.1.3")))
    }

    @Test("opening the panel asks again only when the answer is old")
    func staleness() async throws {
        let feed = SwitchableFeed(version: "0.1.2")
        let clock = Clock()
        let monitor = Self.monitor(feed: feed, clock: clock)

        await monitor.checkIfStale()
        clock.date += UpdateMonitor.maxAge - 1
        await monitor.checkIfStale()
        #expect(await feed.requests == 1)

        await feed.publish("0.1.3")
        clock.date += 1
        await monitor.checkIfStale()
        #expect(await feed.requests == 2)
        #expect(monitor.state == (try Self.available("0.1.3")))
    }

    @Test("a copy that Homebrew did not install never uses the network")
    func notManaged() async {
        let feed = SwitchableFeed(version: "0.1.3")
        var updater = AppUpdaterTests.updater()
        updater.feed = feed
        updater.fileExists = { _ in false }
        let monitor = UpdateMonitor(updater: updater)

        await monitor.watch()
        await monitor.check()
        await monitor.checkIfStale()

        #expect(monitor.state == .notManaged)
        #expect(await feed.requests == 0)
    }

    @Test("the version row says whether the running version is the latest one")
    func versionRow() throws {
        let title = { Labels.versionTitle(running: "0.1.2", state: $0) }
        let detail = { Labels.versionDetail(running: "0.1.2", state: $0) }
        #expect(title(.upToDate) == "Versione 0.1.2")
        #expect(detail(.upToDate) == "Ultima disponibile")
        #expect(title(try Self.available("0.1.3")) == "Versione 0.1.3 disponibile")
        #expect(detail(try Self.available("0.1.3")) == "In esecuzione la 0.1.2")
        #expect(detail(.checking) == "Controllo in corso")
        #expect(detail(.failed(Self.offline)) == "Controllo non riuscito")
        #expect(detail(.notManaged) == "Non installata con Homebrew")
        #expect(Labels.versionTitle(running: "", state: .notManaged) == "Versione sconosciuta")
    }

    @Test("the notice says that the update restarts the app and what it switches off")
    func notice() {
        #expect(Labels.updateNotice.contains("riavvia"))
        #expect(Labels.updateNotice.contains("caffeinate"))
    }
}
