import Foundation
import ScreenISOCore

protocol UpdateFeedFetching: Sendable {
    /// The text of the cask published in the Homebrew tap.
    func fetchCask() async throws -> String
}

/// Reads the cask from the tap: the version written there is exactly the one `brew upgrade` installs.
struct TapFeed: UpdateFeedFetching {
    static let url = "https://raw.githubusercontent.com/mbilo126/homebrew-screeniso/HEAD/Casks/screeniso.rb"
    static let limit = 64 * 1024

    var fetcher: any HTTPFetching = URLSessionFetcher(timeout: 20)

    func fetchCask() async throws -> String {
        guard let url = URL(string: Self.url) else {
            throw AppError.updateCheckFailed(message: Self.url)
        }
        do {
            return String(decoding: try await fetcher.data(from: url, limit: Self.limit), as: UTF8.self)
        } catch let error as ScreenISOError {
            // The panel shows the reason next to "Controllo degli aggiornamenti non riuscito".
            guard case .downloadFailed(_, let message) = error else { throw error }
            throw AppError.updateCheckFailed(message: message)
        }
    }
}

/// Checks the tap for a newer version and installs it with Homebrew. Nothing is installed without a request:
/// the update replaces the app and needs a restart, which releases the power assertions.
struct AppUpdater: Sendable {
    static let brewPath = "/opt/homebrew/bin/brew"
    static let caskroomPath = "/opt/homebrew/Caskroom/screeniso"
    static let caskName = "mbilo126/screeniso/screeniso"
    static let installedAppPath = "/Applications/ScreenISO.app"
    static let errorDetailLimit = 300

    var runningVersion: String = AppUpdater.bundleVersion
    var bundlePath: String = Bundle.main.bundlePath
    var feed: any UpdateFeedFetching = TapFeed()
    var runner: any CommandRunning = ProcessCommandRunner()
    var fileExists: @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    var versionOnDisk: @Sendable () throws -> String = { try AppUpdater.readVersion(ofAppAt: installedAppPath) }

    static var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// True for the copy Homebrew installed. A copy built from source is left alone: `brew` does not know it.
    var isManagedByHomebrew: Bool {
        bundlePath == Self.installedAppPath && fileExists(Self.brewPath) && fileExists(Self.caskroomPath)
    }

    static func caskVersion(in cask: String) -> SemanticVersion? {
        let prefix = "version \""
        for line in cask.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("\""), trimmed.count > prefix.count else { continue }
            return SemanticVersion(String(trimmed.dropFirst(prefix.count).dropLast()))
        }
        return nil
    }

    /// The version in the tap when it is newer than the running one.
    func availableUpdate() async throws -> SemanticVersion? {
        guard let running = SemanticVersion(runningVersion) else {
            throw AppError.updateCheckFailed(message: "versione in esecuzione non valida: \(runningVersion)")
        }
        let cask = try await feed.fetchCask()
        guard let published = Self.caskVersion(in: cask) else {
            throw AppError.updateCheckFailed(message: "il cask nel tap non ha una versione leggibile")
        }
        return published > running ? published : nil
    }

    /// Runs `brew update` and `brew upgrade` for the cask. Started from inside the app, `brew` does not quit it: the
    /// caller restarts.
    func install() async throws {
        // `brew upgrade` alone skips the tap when auto-update is disabled or ran less than five minutes ago: it then
        // takes the old version for the latest one and exits with 0.
        let update = try await runner.run(Self.brewPath, arguments: ["update"])
        if update.exitCode != 0 {
            // Also the outcome when any other tap of the user cannot be fetched, with this one refreshed all the same.
            AppLog.app.error("brew_update_failed exit_code=\(update.exitCode, privacy: .public)")
        }
        let upgrade = try await runner.run(Self.brewPath, arguments: ["upgrade", "--cask", Self.caskName])
        guard upgrade.exitCode == 0 else {
            throw AppError.updateInstallFailed(message: Self.lastLines(of: upgrade.stderr))
        }
        // `brew` also exits with 0 when it finds nothing to upgrade.
        let installed = try versionOnDisk()
        guard let installedVersion = SemanticVersion(installed), let running = SemanticVersion(runningVersion),
            installedVersion > running
        else {
            let outcome = "brew ha lasciato installata la versione \(installed)"
            throw AppError.updateInstallFailed(
                message: update.exitCode == 0 ? outcome : "\(outcome). \(Self.lastLines(of: update.stderr))")
        }
    }

    static func readVersion(ofAppAt path: String) throws -> String {
        let url = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        } catch {
            throw AppError.updateInstallFailed(message: "\(url.path). \(error.localizedDescription)")
        }
        guard let version = (plist as? [String: Any])?["CFBundleShortVersionString"] as? String else {
            throw AppError.updateInstallFailed(message: "\(url.path) non ha una versione")
        }
        return version
    }

    static func lastLines(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.suffix(errorDetailLimit))
    }
}
