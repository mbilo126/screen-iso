import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("Screen saver picker")
@MainActor
struct ScreenSaverPickerTests {
    typealias Sandbox = ScreenSaverInstallerTests.Sandbox
    typealias RecordingRunner = ScreenSaverInstallerTests.RecordingRunner

    /// Stands in for the wallpaper store.
    final class FakeSelector: ScreenSaverSelecting, @unchecked Sendable {
        var current: URL?
        var readError: ScreenISOError?
        var selectError: ScreenISOError?
        private(set) var selections: [URL] = []
        /// Whether the chosen bundle was already on disk when it was selected.
        private(set) var existedWhenSelected: [Bool] = []

        func selected() throws -> URL? {
            if let readError { throw readError }
            return current
        }

        func select(_ saver: URL) async throws {
            selections.append(saver)
            existedWhenSelected.append(FileManager.default.fileExists(atPath: saver.path))
            if let selectError { throw selectError }
            current = saver
        }
    }

    static let truchet = ScreenSaverCatalog.options[0]
    static let clawd = ScreenSaverCatalog.options[1]

    private func picker(
        _ sandbox: Sandbox, selector: FakeSelector, runner: RecordingRunner = RecordingRunner()
    ) throws -> ScreenSaverPicker {
        ScreenSaverPicker(
            installer: sandbox.installer(try sandbox.fakeBundle(), runner: runner), selector: selector,
            communityInstaller: CommunitySaverInstaller(folder: sandbox.folder, runner: runner))
    }

    @Test("the catalog offers every saver the app installs, with a text for each")
    func catalog() {
        #expect(ScreenSaverCatalog.options.map(\.id) == SystemStatusReader.screenSaverNames)
        #expect(ScreenSaverCatalog.options.allSatisfy { !$0.title.isEmpty && !$0.summary.isEmpty })
    }

    @Test("every saver has its preview video in the repository")
    func previewsCommitted() {
        let previews = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Previews", isDirectory: true)
        for option in ScreenSaverCatalog.options {
            let video = previews.appendingPathComponent("\(option.id).mp4")
            #expect(FileManager.default.fileExists(atPath: video.path), "\(video.path) is missing")
        }
    }

    @Test("the saver macOS uses is the one shown as in use")
    func load() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        try await sandbox.installer(try sandbox.fakeBundle(), runner: RecordingRunner()).install()
        let selector = FakeSelector()
        selector.current = URL(fileURLWithPath: sandbox.folder.path + "/ScreenISOClawd.saver")
        let picker = try picker(sandbox, selector: selector)
        #expect(picker.selection == .loading)

        picker.load()

        #expect(picker.isSelected(Self.clawd))
        #expect(!picker.isSelected(Self.truchet))
    }

    @Test("a saver macOS still points to but that was removed is not in use, and choosing it installs it again")
    func removedSaver() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let selector = FakeSelector()
        selector.current = URL(fileURLWithPath: sandbox.folder.path + "/ScreenISOClawd.saver")
        let picker = try picker(sandbox, selector: selector)

        picker.load()
        #expect(picker.selection == .loaded(nil))

        await picker.choose(Self.clawd)
        #expect(selector.existedWhenSelected == [true])
        #expect(picker.isSelected(Self.clawd))

        picker.load()
        #expect(picker.isSelected(Self.clawd))
    }

    @Test("a saver that is not one of the options shows none in use")
    func otherSaver() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let selector = FakeSelector()
        selector.current = URL(fileURLWithPath: "/Library/Screen Savers/Other.saver")
        let picker = try picker(sandbox, selector: selector)

        picker.load()

        #expect(picker.selection == .loaded(nil))
    }

    @Test("a choice that cannot be read is shown as a failure, and reading again recovers")
    func readFailure() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let selector = FakeSelector()
        let failure = ScreenISOError.fileReadFailed(path: "/tmp/store", message: "missing")
        selector.readError = failure
        let picker = try picker(sandbox, selector: selector)

        picker.load()
        #expect(picker.selection == .failed(DisplayedError(failure)))

        selector.readError = nil
        picker.load()
        #expect(picker.selection == .loaded(nil))
    }

    @Test("choosing installs the savers before macOS is pointed at one of them")
    func choose() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let selector = FakeSelector()
        let runner = RecordingRunner()
        let picker = try picker(sandbox, selector: selector, runner: runner)

        await picker.choose(Self.clawd)

        #expect(selector.selections.map(\.lastPathComponent) == ["ScreenISOClawd.saver"])
        #expect(selector.existedWhenSelected == [true])
        #expect(picker.isSelected(Self.clawd))
        #expect(picker.applying == nil)
        #expect(picker.choiceError == nil)
        #expect(await runner.commands == [["/usr/bin/pkill"] + ScreenSaverInstaller.hostReloadArguments()])
    }

    @Test("a choice that fails keeps the saver shown before and reports why")
    func chooseFailure() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        try await sandbox.installer(try sandbox.fakeBundle(), runner: RecordingRunner()).install()
        let selector = FakeSelector()
        selector.current = URL(fileURLWithPath: sandbox.folder.path + "/ScreenISOSaver.saver")
        selector.selectError = .screenSaverSelectionNotApplied
        let picker = try picker(sandbox, selector: selector)
        picker.load()

        await picker.choose(Self.clawd)

        #expect(picker.isSelected(Self.truchet))
        #expect(picker.choiceError == DisplayedError(ScreenISOError.screenSaverSelectionNotApplied))
        #expect(picker.applying == nil)
    }

    @Test("when the savers cannot be installed the choice of macOS is left alone")
    func installFailure() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let selector = FakeSelector()
        let installer = sandbox.installer(try sandbox.fakeBundle(withSavers: []), runner: RecordingRunner())
        let picker = ScreenSaverPicker(
            installer: installer, selector: selector,
            communityInstaller: CommunitySaverInstaller(folder: sandbox.folder, runner: RecordingRunner()))

        await picker.choose(Self.clawd)

        #expect(selector.selections.isEmpty)
        #expect(picker.choiceError?.code == "saver_resource_missing")
    }

    @Test("a failed choice says how to make it by hand")
    func fallback() {
        #expect(Labels.saverPickerFallback(.wallpaper).contains("Sfondo"))
        #expect(Labels.saverPickerFallback(.screenSaver).contains("Salvaschermo"))
    }
}
