import Foundation
import Testing

@testable import ScreenISOCore

@MainActor
@Suite("System status")
struct SystemStatusTests {
    @Test("aggregates every probe")
    func aggregates() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let saver = directory.file("Screen Savers/ScreenISOSaver.saver")
        try FileManager.default.createDirectory(at: saver, withIntermediateDirectories: true)
        let sudoersRule = directory.file("sudoers.d/screeniso")
        try FileManager.default.createDirectory(
            at: sudoersRule.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: sudoersRule)
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(.delay(seconds: 300), raw: "screenLock delay is 300 seconds"),
            lidSleep: FakeLidSleep(sleepDisabled: true, sudoRuleActive: false),
            screenLock: FakeScreenLock(),
            biometry: FakeBiometry(available: true),
            screenSaverURLs: [saver],
            screenSaversFolder: directory.file("Screen Savers"),
            sudoersRuleURL: sudoersRule,
            wallpaperStoreURL: try wallpaperStore(in: directory, mentioning: saver.path)
        )

        let status = try await reader.read()

        #expect(
            status
                == SystemStatus(
                    screenLockPolicy: .delay(seconds: 300),
                    screenLockPolicyRaw: "screenLock delay is 300 seconds",
                    sleepDisabled: true,
                    sudoRuleInstalled: true,
                    lockSymbolResolvable: true,
                    touchIDAvailable: true,
                    screenSaverInstalled: true,
                    screenSaverSelected: true
                )
        )
        #expect(status.screenLockCompliant == false)
    }

    @Test("an unresolvable symbol and a missing saver are reported, not thrown")
    func negativeProbes() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let screenLock = FakeScreenLock()
        screenLock.symbolError = .lockSymbolUnavailable(detail: "missing")
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(),
            lidSleep: FakeLidSleep(),
            screenLock: screenLock,
            biometry: FakeBiometry(available: false),
            screenSaverURLs: [directory.file("Screen Savers/ScreenISOSaver.saver")],
            screenSaversFolder: directory.file("Screen Savers"),
            sudoersRuleURL: directory.file("sudoers.d/screeniso"),
            wallpaperStoreURL: directory.file("Store/Index.plist")
        )

        let status = try await reader.read()

        #expect(status.lockSymbolResolvable == false)
        #expect(status.screenSaverInstalled == false)
        #expect(status.screenSaverSelected == false)
        #expect(status.sudoRuleInstalled == false)
        #expect(status.touchIDAvailable == false)
        #expect(status.screenLockCompliant)
    }

    @Test("JSON for --status")
    func json() throws {
        let status = SystemStatus(
            screenLockPolicy: .immediate,
            screenLockPolicyRaw: "screenLock delay is immediate",
            sleepDisabled: false,
            sudoRuleInstalled: true,
            lockSymbolResolvable: true,
            touchIDAvailable: false,
            screenSaverInstalled: false,
            screenSaverSelected: false
        )
        let object = try JSONSerialization.jsonObject(with: Data(try status.jsonString().utf8)) as? [String: Any]
        #expect(
            Set(object?.keys.map { $0 } ?? []) == [
                "screenLockPolicy", "screenLockPolicyRaw", "screenLockCompliant", "sleepDisabled", "sudoRuleInstalled",
                "lockSymbolResolvable", "touchIDAvailable", "screenSaverInstalled", "screenSaverSelected",
                "communitySaverInstalled",
            ]
        )
        #expect(try JSONCoding.decoder().decode(SystemStatus.self, from: Data(try status.jsonString().utf8)) == status)
    }

    @Test("a store that only mentions other savers reads as not selected")
    func otherSaverSelected() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(),
            lidSleep: FakeLidSleep(),
            screenLock: FakeScreenLock(),
            biometry: FakeBiometry(available: false),
            screenSaverURLs: [directory.file("Screen Savers/ScreenISOSaver.saver")],
            screenSaversFolder: directory.file("Screen Savers"),
            sudoersRuleURL: directory.file("sudoers.d/screeniso"),
            wallpaperStoreURL: try wallpaperStore(in: directory, mentioning: "/Library/Screen Savers/Other.saver")
        )

        #expect(try await reader.read().screenSaverSelected == false)
    }

    @Test("with the Clawd saver alone installed and selected, both probes are true")
    func clawdOnly() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let urls = SystemStatusReader.screenSaverNames.map { directory.file("Screen Savers/\($0).saver") }
        let clawd = try #require(urls.last)
        try FileManager.default.createDirectory(at: clawd, withIntermediateDirectories: true)
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(),
            lidSleep: FakeLidSleep(),
            screenLock: FakeScreenLock(),
            biometry: FakeBiometry(available: false),
            screenSaverURLs: urls,
            screenSaversFolder: directory.file("Screen Savers"),
            sudoersRuleURL: directory.file("sudoers.d/screeniso"),
            wallpaperStoreURL: try wallpaperStore(in: directory, mentioning: clawd.path)
        )

        let status = try await reader.read()

        #expect(status.screenSaverInstalled)
        #expect(status.screenSaverSelected)
    }

    @Test("a community saver alone counts as installed and selected; other bundles in the folder do not")
    func communityOnly() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let folder = directory.file("Screen Savers")
        let community = folder.appendingPathComponent("ScreenISO-onde.saver", isDirectory: true)
        for bundle in [community, folder.appendingPathComponent("ScreenISO-Bad_Name.saver", isDirectory: true)] {
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        }
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(),
            lidSleep: FakeLidSleep(),
            screenLock: FakeScreenLock(),
            biometry: FakeBiometry(available: false),
            screenSaverURLs: SystemStatusReader.screenSaverNames.map { directory.file("Screen Savers/\($0).saver") },
            screenSaversFolder: folder,
            sudoersRuleURL: directory.file("sudoers.d/screeniso"),
            wallpaperStoreURL: try wallpaperStore(in: directory, mentioning: community.path)
        )

        let status = try await reader.read()

        #expect(status.screenSaverInstalled == false)
        #expect(status.communitySaverInstalled)
        #expect(status.screenSaverSelected)
    }

    @Test("without community savers the folder adds nothing")
    func noCommunity() async throws {
        let directory = try TemporaryDirectory()
        defer { removeDirectory(directory) }
        let folder = directory.file("Screen Savers")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("Other.saver", isDirectory: true), withIntermediateDirectories: true)
        let reader = SystemStatusReader(
            lockPolicy: FakeLockPolicy(),
            lidSleep: FakeLidSleep(),
            screenLock: FakeScreenLock(),
            biometry: FakeBiometry(available: false),
            screenSaverURLs: [],
            screenSaversFolder: folder,
            sudoersRuleURL: directory.file("sudoers.d/screeniso"),
            wallpaperStoreURL: try wallpaperStore(in: directory, mentioning: "/Library/Screen Savers/Other.saver")
        )

        let status = try await reader.read()

        #expect(status.communitySaverInstalled == false)
        #expect(status.screenSaverSelected == false)
    }

    @Test("the default saver locations are both bundles in the user's Screen Savers folder")
    func defaultLocations() {
        #expect(
            SystemStatusReader.defaultScreenSaverURLs.map(\.lastPathComponent) == [
                "ScreenISOSaver.saver", "ScreenISOClawd.saver",
            ])
        #expect(
            SystemStatusReader.defaultScreenSaverURLs.allSatisfy {
                $0.deletingLastPathComponent() == SystemStatusReader.defaultScreenSaversFolder
            })
    }

    /// Mimics the real store: a binary plist whose saver choice is itself a nested binary plist.
    private func wallpaperStore(in directory: TemporaryDirectory, mentioning path: String) throws -> URL {
        let configuration = try PropertyListSerialization.data(
            fromPropertyList: ["module": ["relative": "file://\(path)"]], format: .binary, options: 0)
        let store = try PropertyListSerialization.data(
            fromPropertyList: ["AllSpacesAndDisplays": ["Idle": ["Configuration": configuration]]],
            format: .binary,
            options: 0
        )
        let url = directory.file("Store/Index.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try store.write(to: url)
        return url
    }

    private func removeDirectory(_ directory: TemporaryDirectory) {
        do {
            try directory.remove()
        } catch {
            Issue.record(error)
        }
    }
}
