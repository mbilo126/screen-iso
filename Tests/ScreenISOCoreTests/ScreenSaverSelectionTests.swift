import Foundation
import Testing

@testable import ScreenISOCore

@Suite("Screen saver selection")
struct ScreenSaverSelectionTests {
    static let truchet = URL(fileURLWithPath: "/Users/someone/Library/Screen Savers/ScreenISOSaver.saver")
    static let clawd = URL(fileURLWithPath: "/Users/someone/Library/Screen Savers/ScreenISOClawd.saver")
    static let date = Date(timeIntervalSince1970: 1_800_000_000)

    /// A store in a temporary folder and a runner that can act as the agent overwriting it.
    final class Sandbox {
        let directory: TemporaryDirectory
        let storeURL: URL
        let backupURL: URL

        init(_ store: [String: Any]) throws {
            directory = try TemporaryDirectory()
            storeURL = directory.file("Store/Index.plist")
            backupURL = directory.file("Backup/wallpaper-store-backup.plist")
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: store, format: .binary, options: 0).write(to: storeURL)
        }

        func selector(
            runner: any CommandRunning = AgentRunner(), settle: @escaping @Sendable () async throws -> Void = {}
        ) -> WallpaperStoreSelector {
            WallpaperStoreSelector(
                storeURL: storeURL, backupURL: backupURL, runner: runner, userID: 501,
                now: { ScreenSaverSelectionTests.date }, settle: settle)
        }

        func store() throws -> [String: Any] {
            try #require(
                try PropertyListSerialization.propertyList(from: Data(contentsOf: storeURL), format: nil)
                    as? [String: Any])
        }

        func cleanUp() {
            do {
                try directory.remove()
            } catch {
                Issue.record(error)
            }
        }
    }

    actor AgentRunner: CommandRunning {
        private(set) var commands: [[String]] = []
        private let exitCode: Int32

        init(exitCode: Int32 = 0) {
            self.exitCode = exitCode
        }

        func run(_ executable: String, arguments: [String]) async throws -> CommandOutput {
            commands.append([executable] + arguments)
            return CommandOutput(exitCode: exitCode, stdout: "", stderr: exitCode > 1 ? "denied" : "")
        }
    }

    // MARK: - Fixtures with the format read on macOS 26.6

    static func plist(_ value: [String: Any]) -> Data {
        // A literal dictionary of plist types always encodes.
        try! PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    static func saverChoice(_ url: URL) -> [String: Any] {
        content(
            provider: "com.apple.wallpaper.choice.screen-saver",
            configuration: plist(["module": ["relative": url.absoluteString]]))
    }

    static func imageChoice(_ name: String) -> [String: Any] {
        content(
            provider: "com.apple.wallpaper.choice.image",
            configuration: plist(["url": ["relative": "file:///\(name)"]]))
    }

    static func content(provider: String, configuration: Data) -> [String: Any] {
        [
            "LastSet": date, "LastUse": date,
            "Content": [
                "Choices": [["Provider": provider, "Files": [Any](), "Configuration": configuration]],
                "Shuffle": "$null",
                "EncodedOptionValues": plist(["values": [String: Any]()]),
            ] as [String: Any],
        ]
    }

    static func individual(saver: URL, image: String) -> [String: Any] {
        ["Type": "individual", "Desktop": imageChoice(image), "Idle": saverChoice(saver)]
    }

    static func realStore(saver: URL) -> [String: Any] {
        [
            "AllSpacesAndDisplays": ["Type": "idle", "Idle": saverChoice(saver)],
            "SystemDefault": individual(saver: saver, image: "default.jpg"),
            "Displays": ["D1": individual(saver: saver, image: "display.jpg")],
            "Spaces": [
                "S1": [
                    "Default": individual(saver: saver, image: "space.jpg"),
                    "Displays": ["D1": individual(saver: saver, image: "space-display.jpg")],
                ] as [String: Any]
            ],
        ]
    }

    /// The store without the entries of the screen saver: what a selection must leave as it was.
    static func withoutIdle(_ value: Any) -> Any {
        guard var dictionary = value as? [String: Any] else { return value }
        dictionary["Idle"] = nil
        return dictionary.mapValues { withoutIdle($0) }
    }

    // MARK: - Reading

    @Test("the selected saver is the one for all spaces and displays")
    func selected() throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        #expect(try sandbox.selector().selected()?.path == Self.clawd.path)
    }

    @Test("a stale entry of one space does not hide the shared choice")
    func sharedEntryWins() throws {
        var store = Self.realStore(saver: Self.clawd)
        store["SystemDefault"] = Self.individual(saver: Self.truchet, image: "default.jpg")
        let sandbox = try Sandbox(store)
        defer { sandbox.cleanUp() }
        #expect(try sandbox.selector().selected()?.path == Self.clawd.path)
    }

    @Test("different savers on different displays read as none selected")
    func mixed() throws {
        let sandbox = try Sandbox([
            "Displays": [
                "D1": Self.individual(saver: Self.clawd, image: "a.jpg"),
                "D2": Self.individual(saver: Self.truchet, image: "b.jpg"),
            ]
        ])
        defer { sandbox.cleanUp() }
        #expect(try sandbox.selector().selected() == nil)
    }

    @Test("a screen saver of the system reads as none selected")
    func systemSaver() throws {
        let sandbox = try Sandbox(["AllSpacesAndDisplays": ["Type": "idle", "Idle": Self.imageChoice("photo.jpg")]])
        defer { sandbox.cleanUp() }
        #expect(try sandbox.selector().selected() == nil)
    }

    @Test("a missing store fails loud")
    func missingStore() throws {
        let sandbox = try Sandbox([:])
        defer { sandbox.cleanUp() }
        try FileManager.default.removeItem(at: sandbox.storeURL)
        #expect(throws: ScreenISOError.self) { try sandbox.selector().selected() }
    }

    @Test("a store that is not a property list fails loud")
    func corruptStore() throws {
        let sandbox = try Sandbox([:])
        defer { sandbox.cleanUp() }
        try Data("not a plist".utf8).write(to: sandbox.storeURL)
        let error = #expect(throws: ScreenISOError.self) { try sandbox.selector().selected() }
        #expect(error?.code == "screen_saver_store_unrecognized")
    }

    // MARK: - Selecting

    @Test("a selection changes every screen saver entry and nothing else")
    func select() async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        let before = try sandbox.store()

        try await sandbox.selector().select(Self.truchet)

        let after = try sandbox.store()
        #expect(try sandbox.selector().selected()?.path == Self.truchet.path)
        #expect(NSDictionary(dictionary: after).isEqual(to: Self.realStore(saver: Self.truchet)))
        #expect((Self.withoutIdle(before) as? NSDictionary) == (Self.withoutIdle(after) as? NSDictionary))
    }

    @Test("the saver is written as macOS writes it: an escaped file URL without a trailing slash")
    func writtenURL() async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        let directory = URL(fileURLWithPath: Self.truchet.path, isDirectory: true)

        try await sandbox.selector().select(directory)

        let data = try Data(contentsOf: sandbox.storeURL)
        let expected = "file:///Users/someone/Library/Screen%20Savers/ScreenISOSaver.saver"
        let nested = try #require(expected.data(using: .utf8))
        #expect(data.range(of: nested) != nil)
        #expect(data.range(of: nested + Data("/".utf8)) == nil)
    }

    @Test("a wallpaper also used as screen saver stays the wallpaper")
    func linked() async throws {
        let sandbox = try Sandbox([
            "AllSpacesAndDisplays": ["Type": "linked", "Linked": Self.imageChoice("aerial")]
        ])
        defer { sandbox.cleanUp() }

        try await sandbox.selector().select(Self.clawd)

        let entry = try #require(try sandbox.store()["AllSpacesAndDisplays"] as? [String: Any])
        #expect(entry["Type"] as? String == "individual")
        #expect(entry["Linked"] == nil)
        #expect(
            NSDictionary(dictionary: try #require(entry["Desktop"] as? [String: Any]))
                .isEqual(to: Self.imageChoice("aerial")))
        #expect(try sandbox.selector().selected()?.path == Self.clawd.path)
    }

    @Test("the store as it was is kept in the backup")
    func backup() async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        let original = try Data(contentsOf: sandbox.storeURL)

        try await sandbox.selector().select(Self.truchet)

        #expect(try Data(contentsOf: sandbox.backupURL) == original)
    }

    @Test("a store without screen saver entries is left untouched")
    func unrecognized() async throws {
        let sandbox = try Sandbox(["SystemDefault": ["Type": "desktop", "Desktop": Self.imageChoice("a.jpg")]])
        defer { sandbox.cleanUp() }
        let original = try Data(contentsOf: sandbox.storeURL)
        let runner = AgentRunner()

        await #expect(throws: ScreenISOError.screenSaverStoreUnrecognized(detail: "no screen saver entry")) {
            try await sandbox.selector(runner: runner).select(Self.truchet)
        }
        #expect(try Data(contentsOf: sandbox.storeURL) == original)
        #expect(await runner.commands.isEmpty)
    }

    @Test("the agent of this user alone is restarted, and it may not be running", arguments: [0, 1] as [Int32])
    func restartsAgent(exitCode: Int32) async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        let runner = AgentRunner(exitCode: exitCode)

        try await sandbox.selector(runner: runner).select(Self.truchet)

        #expect(await runner.commands == [["/usr/bin/pkill", "-U", "501", "-x", "WallpaperAgent"]])
    }

    @Test("a pkill failure fails loud")
    func pkillFailure() async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }

        await #expect(
            throws: ScreenISOError.commandFailed(executable: "/usr/bin/pkill", exitCode: 2, stderr: "denied")
        ) {
            try await sandbox.selector(runner: AgentRunner(exitCode: 2)).select(Self.truchet)
        }
    }

    @Test("an agent that writes the old choice back is reported")
    func overwritten() async throws {
        let sandbox = try Sandbox(Self.realStore(saver: Self.clawd))
        defer { sandbox.cleanUp() }
        let storeURL = sandbox.storeURL
        let backupURL = sandbox.backupURL

        await #expect(throws: ScreenISOError.screenSaverSelectionNotApplied) {
            try await sandbox.selector(settle: {
                try Data(contentsOf: backupURL).write(to: storeURL)
            }).select(Self.truchet)
        }
    }
}
