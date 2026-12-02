import CryptoKit
import Foundation

/// A community saver found in the user's Screen Savers folder, as its own `Info.plist` describes it.
public struct InstalledCommunitySaver: Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: String
    /// From `ScreenISOAuthorName`, which the community build writes; nil for a bundle without it.
    public var author: String?

    public init(id: String, name: String, version: String, author: String? = nil) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
    }

    public var bundleName: String { CommunitySaver.bundleName(for: id) }
}

/// Installs the savers of the community catalog in the user's Screen Savers folder. The archive must match the SHA-256
/// written in the catalog before it is unpacked, and the bundle must match its entry before it replaces anything.
public struct CommunitySaverInstaller: Sendable {
    public static let dittoPath = "/usr/bin/ditto"
    public static let codesignPath = "/usr/bin/codesign"
    public static let archiveLimit = 20 * 1024 * 1024

    public let folder: URL
    private let fetcher: any HTTPFetching
    private let runner: any CommandRunning
    private let temporaryRoot: URL

    public init(
        folder: URL = SystemStatusReader.defaultScreenSaversFolder,
        fetcher: any HTTPFetching = URLSessionFetcher(),
        runner: any CommandRunning = ProcessCommandRunner(),
        temporaryRoot: URL = FileManager.default.temporaryDirectory
    ) {
        self.folder = folder
        self.fetcher = fetcher
        self.runner = runner
        self.temporaryRoot = temporaryRoot
    }

    public func destination(of id: String) -> URL {
        folder.appendingPathComponent("\(CommunitySaver.bundleName(for: id)).saver", isDirectory: true)
    }

    /// Every community saver in the folder. A bundle whose `Info.plist` cannot be read is an error, not a gap.
    public func installedSavers() throws -> [InstalledCommunitySaver] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw ScreenISOError.fileReadFailed(path: folder.path, message: error.localizedDescription)
        }
        return try names.sorted().compactMap { name in
            guard name.hasSuffix(".saver"), let id = CommunitySaver.id(ofBundleNamed: String(name.dropLast(6)))
            else { return nil }
            return try installedSaver(id: id)
        }
    }

    /// Nil when the saver is not installed.
    public func installedSaver(id: String) throws -> InstalledCommunitySaver? {
        let bundle = destination(of: id)
        guard FileManager.default.fileExists(atPath: bundle.path) else { return nil }
        let info = try Self.readInfo(of: bundle)
        let name = (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String ?? id
        return InstalledCommunitySaver(
            id: id, name: name, version: info["CFBundleShortVersionString"] as? String ?? "",
            author: info["ScreenISOAuthorName"] as? String)
    }

    /// Downloads, checks and puts the saver in place. Returns true when an older copy was replaced, so the process
    /// that hosts the savers must be restarted to load the new code.
    public func install(_ saver: CommunitySaver) async throws -> Bool {
        let archive = try await fetcher.data(from: saver.archiveURL, limit: Self.archiveLimit)
        guard Self.sha256(of: archive) == saver.archiveSHA256 else {
            throw ScreenISOError.communitySaverRejected(
                name: saver.name, detail: "SHA-256 diverso da quello del catalogo")
        }

        let work = temporaryRoot.appendingPathComponent("ScreenISO-\(UUID().uuidString)", isDirectory: true)
        defer { StagedCopy.removeLeftover(work) }
        let zip = work.appendingPathComponent("archive.zip")
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try archive.write(to: zip)
        } catch {
            throw ScreenISOError.fileWriteFailed(path: zip.path, message: error.localizedDescription)
        }
        try await run(Self.dittoPath, ["-x", "-k", zip.path, unpacked.path])

        let bundleFile = "\(saver.bundleName).saver"
        let content: [String]
        do {
            content = try FileManager.default.contentsOfDirectory(atPath: unpacked.path)
        } catch {
            throw ScreenISOError.fileReadFailed(path: unpacked.path, message: error.localizedDescription)
        }
        guard content == [bundleFile] else {
            throw ScreenISOError.communitySaverRejected(
                name: saver.name, detail: "l'archivio contiene \(content.sorted().joined(separator: ", "))")
        }
        let bundle = unpacked.appendingPathComponent(bundleFile, isDirectory: true)
        try Self.validate(bundle, against: saver)
        let signature = try await runner.run(Self.codesignPath, arguments: ["--verify", "--strict", bundle.path])
        guard signature.exitCode == 0 else {
            throw ScreenISOError.communitySaverRejected(
                name: saver.name,
                detail: "firma non valida. \(signature.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        let replaced = try StagedCopy.place(bundle, at: destination(of: saver.id))
        Log.system.info(
            "community_saver_installed id=\(saver.id, privacy: .public) version=\(saver.version, privacy: .public) replaced=\(replaced)"
        )
        return replaced
    }

    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The build writes the `Info.plist` from the catalog entry: anything else means the archive is not that saver.
    static func validate(_ bundle: URL, against saver: CommunitySaver) throws {
        let info = try readInfo(of: bundle)
        let expected = [
            "CFBundleIdentifier": saver.bundleIdentifier,
            "CFBundleShortVersionString": saver.version,
            "CFBundleExecutable": saver.bundleName,
            "NSPrincipalClass": CommunitySaver.principalClass(for: saver.id),
        ]
        for (key, value) in expected.sorted(by: { $0.key < $1.key }) where info[key] as? String != value {
            throw ScreenISOError.communitySaverRejected(
                name: saver.name, detail: "\(key) è \(info[key].map { "\($0)" } ?? "assente"), atteso \(value)")
        }
        let executable = bundle.appendingPathComponent("Contents/MacOS/\(saver.bundleName)")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ScreenISOError.communitySaverRejected(name: saver.name, detail: "eseguibile mancante")
        }
    }

    static func readInfo(of bundle: URL) throws -> [String: Any] {
        let url = bundle.appendingPathComponent("Contents/Info.plist")
        let value: Any
        do {
            value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        } catch {
            throw ScreenISOError.fileReadFailed(path: url.path, message: error.localizedDescription)
        }
        guard let info = value as? [String: Any] else {
            throw ScreenISOError.fileReadFailed(path: url.path, message: "Info.plist non è un dizionario")
        }
        return info
    }

    private func run(_ executable: String, _ arguments: [String]) async throws {
        let output = try await runner.run(executable, arguments: arguments)
        guard output.exitCode == 0 else {
            throw ScreenISOError.commandFailed(executable: executable, exitCode: output.exitCode, stderr: output.stderr)
        }
    }
}
