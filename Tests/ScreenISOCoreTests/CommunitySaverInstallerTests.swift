import Foundation
import Testing

@testable import ScreenISOCore

/// Answers with fixed bodies by URL and records what was asked.
final class FakeFetcher: HTTPFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [URL: Data]
    private var requested: [URL] = []

    init(_ bodies: [URL: Data] = [:]) {
        self.bodies = bodies
    }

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

/// Runs `ditto` for real, to unpack real archives, and answers `codesign` with a fixed exit code.
struct UnpackingRunner: CommandRunning {
    var codesignExitCode: Int32 = 0

    func run(_ executable: String, arguments: [String]) async throws -> CommandOutput {
        if executable == CommunitySaverInstaller.codesignPath {
            return CommandOutput(exitCode: codesignExitCode, stdout: "", stderr: codesignExitCode == 0 ? "" : "invalid")
        }
        return try await ProcessCommandRunner().run(executable, arguments: arguments)
    }
}

/// A saver bundle as the community CI builds it, zipped with `ditto` like the release.
struct CommunityArchive {
    var info: [String: String]
    var extraItem: String?

    init(_ saver: CommunitySaver, extraItem: String? = nil) {
        info = [
            "CFBundleIdentifier": saver.bundleIdentifier,
            "CFBundleShortVersionString": saver.version,
            "CFBundleExecutable": saver.bundleName,
            "CFBundleName": saver.name,
            "NSPrincipalClass": CommunitySaver.principalClass(for: saver.id),
        ]
        self.extraItem = extraItem
    }

    func zip(in directory: TemporaryDirectory, bundleName: String) async throws -> Data {
        let id = UUID().uuidString
        let parent = directory.file("archive-\(id)")
        let bundle = parent.appendingPathComponent("\(bundleName).saver", isDirectory: true)
        let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let executable = macOS.appendingPathComponent(info["CFBundleExecutable"] ?? bundleName)
        try Data("binary".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let zip = directory.file("archive-\(id).zip")
        // `--keepParent` puts the bundle at the root of the archive, as the release does. With an extra item the
        // content of the parent folder goes at the root instead: the bundle and the extra item side by side.
        var arguments = ["-c", "-k", "--keepParent", bundle.path, zip.path]
        if let extraItem {
            try Data("extra".utf8).write(to: parent.appendingPathComponent(extraItem))
            arguments = ["-c", "-k", parent.path, zip.path]
        }
        let output = try await ProcessCommandRunner().run("/usr/bin/ditto", arguments: arguments)
        try #require(output.exitCode == 0, "ditto failed: \(output.stderr)")
        return try Data(contentsOf: zip)
    }
}

@Suite("Community saver installer")
struct CommunitySaverInstallerTests {
    struct Setup {
        let directory: TemporaryDirectory
        let fetcher = FakeFetcher()
        var runner = UnpackingRunner()

        init() throws {
            directory = try TemporaryDirectory()
        }

        var folder: URL { directory.file("Screen Savers") }

        func installer() -> CommunitySaverInstaller {
            CommunitySaverInstaller(
                folder: folder, fetcher: fetcher, runner: runner, temporaryRoot: directory.file("tmp"))
        }

        /// Publishes `archive` for `saver` with its real SHA-256, unless `sha256` says otherwise.
        func publish(_ saver: CommunitySaver, archive: CommunityArchive? = nil, sha256: String? = nil) async throws
            -> CommunitySaver
        {
            let data = try await (archive ?? CommunityArchive(saver)).zip(in: directory, bundleName: saver.bundleName)
            var published = saver
            published.archiveSHA256 = sha256 ?? CommunitySaverInstaller.sha256(of: data)
            fetcher.set(data, for: saver.archiveURL)
            return published
        }

        /// Hidden staged copies in the Screen Savers folder and work folders in the temporary one.
        func leftovers() throws -> [String] {
            let staged = try contents(of: folder).filter { $0.hasPrefix(".") }
            return staged + (try contents(of: directory.file("tmp")))
        }

        private func contents(of url: URL) throws -> [String] {
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: url.path)
        }
    }

    @Test("a checked archive is installed under its bundle name and read back")
    func installs() async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        let saver = try await setup.publish(CommunityFixtures.saver(id: "onde-marine"))

        let replaced = try await setup.installer().install(saver)

        #expect(replaced == false)
        let installed = try setup.installer().installedSaver(id: "onde-marine")
        #expect(installed == InstalledCommunitySaver(id: "onde-marine", name: saver.name, version: "1.0.0"))
        #expect(try setup.installer().installedSavers() == [try #require(installed)])
        #expect(setup.fetcher.requests == [saver.archiveURL])
        #expect(try setup.leftovers().isEmpty)
    }

    @Test("a newer version replaces the installed one and says so")
    func replaces() async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        _ = try await setup.installer().install(try await setup.publish(CommunityFixtures.saver()))
        let newer = try await setup.publish(CommunityFixtures.saver(version: "1.1.0"))

        #expect(try await setup.installer().install(newer))
        #expect(try setup.installer().installedSaver(id: "onde")?.version == "1.1.0")
        #expect(try setup.leftovers().isEmpty)
    }

    @Test("an archive that does not match the catalog SHA-256 is not even unpacked")
    func checksum() async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        let saver = try await setup.publish(CommunityFixtures.saver(), sha256: CommunityFixtures.sha)

        await #expect(
            throws: ScreenISOError.communitySaverRejected(
                name: saver.name, detail: "SHA-256 diverso da quello del catalogo")
        ) {
            try await setup.installer().install(saver)
        }
        #expect(try setup.installer().installedSaver(id: "onde") == nil)
        #expect(!FileManager.default.fileExists(atPath: setup.directory.file("tmp").path))
    }

    @Test(
        "a bundle that is not the catalog entry is refused before anything is replaced",
        arguments: ["CFBundleIdentifier", "CFBundleShortVersionString", "NSPrincipalClass"]
    )
    func mismatch(_ key: String) async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        let entry = CommunityFixtures.saver()
        var archive = CommunityArchive(entry)
        archive.info[key] = "something else"
        let saver = try await setup.publish(entry, archive: archive)

        await #expect {
            try await setup.installer().install(saver)
        } throws: { error in
            guard case .communitySaverRejected(_, let detail) = error as? ScreenISOError else { return false }
            return detail.hasPrefix(key)
        }
        #expect(try setup.installer().installedSaver(id: "onde") == nil)
        #expect(try setup.leftovers().isEmpty)
    }

    @Test("an archive with anything besides the bundle is refused")
    func extraContent() async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        let entry = CommunityFixtures.saver()
        let saver = try await setup.publish(entry, archive: CommunityArchive(entry, extraItem: "run.sh"))

        await #expect {
            try await setup.installer().install(saver)
        } throws: { error in
            (error as? ScreenISOError)?.code == "community_saver_rejected"
        }
        #expect(try setup.installer().installedSaver(id: "onde") == nil)
    }

    @Test("a bundle whose signature does not verify is refused")
    func signature() async throws {
        var setup = try Setup()
        defer { cleanUp(setup.directory) }
        setup.runner = UnpackingRunner(codesignExitCode: 1)
        let saver = try await setup.publish(CommunityFixtures.saver())

        await #expect(
            throws: ScreenISOError.communitySaverRejected(name: saver.name, detail: "firma non valida. invalid")
        ) {
            try await setup.installer().install(saver)
        }
        #expect(try setup.installer().installedSaver(id: "onde") == nil)
    }

    @Test("a failed download leaves the folder as it was")
    func downloadFailure() async throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        let saver = CommunityFixtures.saver()

        await #expect {
            try await setup.installer().install(saver)
        } throws: { error in
            (error as? ScreenISOError)?.code == "download_failed"
        }
        #expect(!FileManager.default.fileExists(atPath: setup.folder.path))
    }

    @Test("only well named community bundles are listed")
    func listing() throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        for name in ["ScreenISOSaver.saver", "ScreenISO-Bad.saver", "Other.saver", "ScreenISO-onde.txt"] {
            try FileManager.default.createDirectory(
                at: setup.folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        #expect(try setup.installer().installedSavers().isEmpty)
        #expect(try setup.installer().installedSaver(id: "onde") == nil)
    }

    @Test("SHA-256 is lowercase hex")
    func digest() {
        #expect(
            CommunitySaverInstaller.sha256(of: Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
