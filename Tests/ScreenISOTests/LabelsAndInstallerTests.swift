import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("Labels")
struct LabelsTests {
    @Test("each power assertion shows its caffeinate flag", arguments: PowerAssertionKind.allCases)
    func caffeinateFlag(_ kind: PowerAssertionKind) {
        #expect(Labels.title(of: kind).hasSuffix("(caffeinate \(kind.caffeinateFlag))"))
    }

    @Test("Schermo acceso says what is really on")
    func awakeDetail() {
        #expect(Labels.awakeDetail(active: []) == "Stop normale")
        #expect(Labels.awakeDetail(active: PowerAssertionKind.keepAwake) == "Non si spegne da solo")
        #expect(Labels.awakeDetail(active: Set(PowerAssertionKind.allCases)) == "Non si spegne da solo")
        #expect(Labels.awakeDetail(active: [.userIsActive, .preventIdleSystemSleep]) == "Solo caffeinate -i -u")
    }

    @Test("Attivo da chiuso says what happens when the lid closes")
    func lidDetail() {
        #expect(Labels.lidDetail(sleepDisabled: true, ruleInstalled: true) == "Niente stop alla chiusura")
        #expect(Labels.lidDetail(sleepDisabled: true, ruleInstalled: false) == "Niente stop alla chiusura")
        #expect(Labels.lidDetail(sleepDisabled: false, ruleInstalled: true) == "Stop alla chiusura")
        #expect(Labels.lidDetail(sleepDisabled: false, ruleInstalled: false) == Labels.lidRuleMissing)
    }

    @Test("screen lock policies are described in Italian")
    func policies() {
        #expect(Labels.description(of: .immediate) == "subito")
        #expect(Labels.description(of: .delay(seconds: 1)) == "dopo 1 secondo")
        #expect(Labels.description(of: .delay(seconds: 300)) == "dopo 300 secondi")
        #expect(Labels.description(of: .off) == "password non richiesta")
        #expect(Labels.description(of: .unrecognized(raw: "???")) == "non riconosciuta (???)")
    }
}

@Suite("Screen saver installer")
@MainActor
struct ScreenSaverInstallerTests {
    static let names = SystemStatusReader.screenSaverNames

    @MainActor
    final class Sandbox {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("ScreenISOTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func fakeBundle(withSavers savers: [String] = SystemStatusReader.screenSaverNames) throws -> Bundle {
            let bundleURL = root.appendingPathComponent("Fake.bundle", isDirectory: true)
            let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            for name in savers {
                let saver = resources.appendingPathComponent("\(name).saver/Contents", isDirectory: true)
                try FileManager.default.createDirectory(at: saver, withIntermediateDirectories: true)
                try Data("plist of \(name)".utf8).write(to: saver.appendingPathComponent("Info.plist"))
            }
            return try #require(Bundle(url: bundleURL))
        }

        var folder: URL {
            root.appendingPathComponent("Screen Savers", isDirectory: true)
        }

        func installer(_ bundle: Bundle, runner: any CommandRunning) -> ScreenSaverInstaller {
            ScreenSaverInstaller(bundle: bundle, folder: folder, runner: runner)
        }

        func cleanUp() {
            do {
                try FileManager.default.removeItem(at: root)
            } catch {
                Issue.record(error, "Could not remove \(root.path)")
            }
        }
    }

    actor RecordingRunner: CommandRunning {
        private(set) var commands: [[String]] = []
        private let output: CommandOutput

        init(exitCode: Int32 = 0, stderr: String = "") {
            output = CommandOutput(exitCode: exitCode, stdout: "", stderr: stderr)
        }

        func run(_ executable: String, arguments: [String]) async throws -> CommandOutput {
            commands.append([executable] + arguments)
            return output
        }
    }

    @Test("the app installs the Truchet and the Clawd saver")
    func names() {
        #expect(Self.names == ["ScreenISOSaver", "ScreenISOClawd"])
    }

    @Test("a first install copies every bundled saver and leaves the host alone")
    func installs() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let runner = RecordingRunner()
        let installer = sandbox.installer(try sandbox.fakeBundle(), runner: runner)

        try await installer.install()

        for name in Self.names {
            let copied = installer.destination(name).appendingPathComponent("Contents/Info.plist")
            #expect(try Data(contentsOf: copied) == Data("plist of \(name)".utf8))
        }
        #expect(try installer.isInstalledCopyCurrent())
        #expect(await runner.commands.isEmpty)
        #expect(try stagedCopies(in: sandbox).isEmpty)
    }

    @Test("a bundle without the savers fails with saver_resource_missing")
    func missingResource() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let installer = sandbox.installer(try sandbox.fakeBundle(withSavers: []), runner: RecordingRunner())

        await #expect(throws: AppError.saverResourceMissing(name: "ScreenISOSaver.saver")) {
            try await installer.install()
        }
        #expect(throws: AppError.saverResourceMissing(name: "ScreenISOSaver.saver")) {
            try installer.isInstalledCopyCurrent()
        }
    }

    @Test("a missing saver fails before anything is copied")
    func partialBundle() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let installer = sandbox.installer(
            try sandbox.fakeBundle(withSavers: ["ScreenISOSaver"]), runner: RecordingRunner())

        await #expect(throws: AppError.saverResourceMissing(name: "ScreenISOClawd.saver")) {
            try await installer.install()
        }
        #expect(!FileManager.default.fileExists(atPath: installer.destination("ScreenISOSaver").path))
    }

    @Test("an older installed copy is detected, replaced, and the host is restarted once")
    func updatesExistingCopy() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let runner = RecordingRunner()
        let bundle = try sandbox.fakeBundle()
        let installer = sandbox.installer(bundle, runner: runner)
        try await installer.install()

        let bundledPlist = try #require(bundle.url(forResource: "ScreenISOClawd", withExtension: "saver"))
            .appendingPathComponent("Contents/Info.plist")
        try Data("newer plist".utf8).write(to: bundledPlist)
        #expect(try installer.isInstalledCopyCurrent() == false)

        try await installer.install()

        let installedPlist = installer.destination("ScreenISOClawd").appendingPathComponent("Contents/Info.plist")
        #expect(try Data(contentsOf: installedPlist) == Data("newer plist".utf8))
        #expect(try installer.isInstalledCopyCurrent())
        #expect(
            await runner.commands == [["/usr/bin/pkill"] + ScreenSaverInstaller.hostReloadArguments()]
        )
        #expect(try stagedCopies(in: sandbox).isEmpty)
    }

    @Test("an install from an older app, with the Truchet saver only, is not current and the update adds Clawd")
    func addsMissingSaver() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let runner = RecordingRunner()
        let installer = sandbox.installer(try sandbox.fakeBundle(), runner: runner)
        try await sandbox.installer(try sandbox.fakeBundle(withSavers: ["ScreenISOSaver"]), runner: runner)
            .install()
        let clawd = installer.destination("ScreenISOClawd")
        try FileManager.default.removeItem(at: clawd)
        #expect(try installer.isInstalledCopyCurrent() == false)

        try await installer.install()

        #expect(FileManager.default.fileExists(atPath: clawd.appendingPathComponent("Contents/Info.plist").path))
        #expect(try installer.isInstalledCopyCurrent())
        #expect(await runner.commands.count == 1)
    }

    @Test("the host is matched by exact name and limited to the current user")
    func hostReloadArguments() {
        #expect(ScreenSaverInstaller.hostReloadArguments(userID: 502) == ["-U", "502", "-x", "legacyScreenSaver"])
    }

    @Test("no running host is not an error, any other pkill failure is")
    func hostReloadExitCodes() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let bundle = try sandbox.fakeBundle()

        try await sandbox.installer(bundle, runner: RecordingRunner(exitCode: 1)).reloadHost()

        await #expect(throws: AppError.saverHostReloadFailed(message: "denied")) {
            try await sandbox.installer(bundle, runner: RecordingRunner(exitCode: 3, stderr: "denied")).reloadHost()
        }
    }

    private func stagedCopies(in sandbox: Sandbox) throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: sandbox.folder.path)
            .filter { $0.hasPrefix(".") }
    }
}

@Suite("Screen saver settings pane")
struct ScreenSaverSettingsPaneTests {
    @Test("macOS 26 and later choose the screen saver inside Wallpaper", arguments: [26, 27])
    func wallpaperPane(osMajorVersion: Int) {
        let pane = ScreenSaverSettingsPane(osMajorVersion: osMajorVersion)
        #expect(pane == .wallpaper)
        #expect(pane.url == "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")
        #expect(pane.openButtonTitle == "Apri Impostazioni Sfondo")
        #expect(pane.selectionHint.contains("Sfondo"))
    }

    @Test("earlier versions have a Screen Saver pane of their own", arguments: [14, 15])
    func screenSaverPane(osMajorVersion: Int) {
        let pane = ScreenSaverSettingsPane(osMajorVersion: osMajorVersion)
        #expect(pane == .screenSaver)
        #expect(pane.url == "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension")
        #expect(pane.openButtonTitle == "Apri Impostazioni Salvaschermo")
    }
}

@Suite("Lock screen settings pane")
struct LockScreenSettingsPaneTests {
    @Test("the password delay is fixed in the Lock Screen pane, never with a Terminal command")
    func pane() {
        #expect(LockScreenSettingsPane.url == "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")
        #expect(LockScreenSettingsPane.hint.contains("Schermata di blocco"))
        #expect(LockScreenSettingsPane.hint.contains("Immediatamente"))
        #expect(!LockScreenSettingsPane.hint.contains("Terminale"))
    }
}

@Suite("Menu bar icon")
@MainActor
struct MenuBarIconTests {
    final class RecordingStore: MenuBarPositionStoring {
        private(set) var values: [String: Double] = [:]

        func set(_ value: Double, forKey defaultName: String) {
            values[defaultName] = value
        }
    }

    @Test("the saved position is the one AppKit reads for the first status item")
    func savesPosition() {
        let store = RecordingStore()

        MenuBarIcon(store: store).savePositionNextToSystemIcons()

        #expect(store.values == ["NSStatusItem Preferred Position Item-0": 1])
    }

    @Test("a panel placed by hand ends under the icon, right edges aligned, as SwiftUI places it")
    func panelUnderIcon() {
        // Frames measured on macOS 26.6 on a 1470x956 screen: icon and panel as SwiftUI placed them.
        let origin = MenuBarIcon.panelOrigin(
            panelSize: NSSize(width: 360, height: 338), iconFrame: NSRect(x: 1141, y: 923, width: 30, height: 33),
            screenFrame: NSRect(x: 0, y: 0, width: 1470, height: 923))

        #expect(origin == NSPoint(x: 811, y: 583))
    }

    @Test("a panel placed by hand stays within the screen of an icon near its left edge")
    func panelWithinScreen() {
        let screen = NSRect(x: 1470, y: 0, width: 1920, height: 1050)

        let origin = MenuBarIcon.panelOrigin(
            panelSize: NSSize(width: 360, height: 338), iconFrame: NSRect(x: 1500, y: 1050, width: 30, height: 30),
            screenFrame: screen)

        #expect(origin.x == screen.minX)
    }

    @Test("the notice says that the app restarts and what it switches off")
    func notice() {
        #expect(Labels.menuBarIconHiddenNotice.contains("riavvia"))
        #expect(Labels.menuBarIconHiddenNotice.contains("caffeinate"))
    }
}
