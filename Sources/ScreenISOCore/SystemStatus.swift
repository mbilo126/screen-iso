import Foundation
import LocalAuthentication

public struct SystemStatus: Codable, Equatable, Sendable {
    public var screenLockPolicy: ScreenLockPolicy
    public var screenLockPolicyRaw: String
    public var screenLockCompliant: Bool
    public var sleepDisabled: Bool
    public var sudoRuleInstalled: Bool
    public var lockSymbolResolvable: Bool
    public var touchIDAvailable: Bool
    /// True when at least one of the ScreenISO savers is in the user's Screen Savers folder.
    public var screenSaverInstalled: Bool
    /// Best effort: true when the system wallpaper store mentions one of the ScreenISO savers, community ones included.
    public var screenSaverSelected: Bool
    /// True when at least one saver of the community catalog is in the user's Screen Savers folder.
    public var communitySaverInstalled: Bool

    public init(
        screenLockPolicy: ScreenLockPolicy,
        screenLockPolicyRaw: String,
        sleepDisabled: Bool,
        sudoRuleInstalled: Bool,
        lockSymbolResolvable: Bool,
        touchIDAvailable: Bool,
        screenSaverInstalled: Bool,
        screenSaverSelected: Bool,
        communitySaverInstalled: Bool = false
    ) {
        self.screenLockPolicy = screenLockPolicy
        self.screenLockPolicyRaw = screenLockPolicyRaw
        self.screenLockCompliant = screenLockPolicy.isCompliant
        self.sleepDisabled = sleepDisabled
        self.sudoRuleInstalled = sudoRuleInstalled
        self.lockSymbolResolvable = lockSymbolResolvable
        self.touchIDAvailable = touchIDAvailable
        self.screenSaverInstalled = screenSaverInstalled
        self.screenSaverSelected = screenSaverSelected
        self.communitySaverInstalled = communitySaverInstalled
    }

    /// Sorted, pretty-printed JSON for `--status`.
    public func jsonString() throws -> String {
        let encoder = JSONCoding.encoder()
        encoder.outputFormatting.insert(.prettyPrinted)
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public protocol BiometryChecking: Sendable {
    func isTouchIDAvailable() -> Bool
}

public struct LocalAuthenticationBiometryChecker: BiometryChecking {
    public init() {}

    public func isTouchIDAvailable() -> Bool {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        if let error {
            Log.system.info(
                "touch_id_unavailable code=\(error.code) reason=\(error.localizedDescription, privacy: .public)")
        }
        return available
    }
}

@MainActor
public final class SystemStatusReader {
    /// Bundle names of the savers shipped with the app: the Truchet pattern and Clawd.
    public nonisolated static let screenSaverNames = ["ScreenISOSaver", "ScreenISOClawd"]

    public nonisolated static var defaultScreenSaversFolder: URL {
        FileLocations.home.appendingPathComponent("Library/Screen Savers", isDirectory: true)
    }

    public static var defaultScreenSaverURLs: [URL] {
        screenSaverNames.map { defaultScreenSaversFolder.appendingPathComponent("\($0).saver", isDirectory: true) }
    }

    private let lockPolicy: any ScreenLockPolicyProviding
    private let lidSleep: any LidSleepControlling
    private let screenLock: any ScreenLockControlling
    private let biometry: any BiometryChecking
    public nonisolated static var defaultWallpaperStoreURL: URL {
        FileLocations.home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }

    private let screenSaverURLs: [URL]
    private let screenSaversFolder: URL
    private let sudoersRuleURL: URL
    private let wallpaperStoreURL: URL

    public init(
        lockPolicy: any ScreenLockPolicyProviding,
        lidSleep: any LidSleepControlling,
        screenLock: any ScreenLockControlling,
        biometry: any BiometryChecking,
        screenSaverURLs: [URL] = SystemStatusReader.defaultScreenSaverURLs,
        screenSaversFolder: URL = SystemStatusReader.defaultScreenSaversFolder,
        sudoersRuleURL: URL = URL(fileURLWithPath: SudoersRule.installPath),
        wallpaperStoreURL: URL = SystemStatusReader.defaultWallpaperStoreURL
    ) {
        self.lockPolicy = lockPolicy
        self.lidSleep = lidSleep
        self.screenLock = screenLock
        self.biometry = biometry
        self.screenSaverURLs = screenSaverURLs
        self.screenSaversFolder = screenSaversFolder
        self.sudoersRuleURL = sudoersRuleURL
        self.wallpaperStoreURL = wallpaperStoreURL
    }

    public static func live() -> SystemStatusReader {
        let runner = ProcessCommandRunner()
        return SystemStatusReader(
            lockPolicy: SysadminctlScreenLockPolicyProvider(runner: runner),
            lidSleep: PmsetLidSleepController(runner: runner),
            screenLock: SystemScreenLockController(),
            biometry: LocalAuthenticationBiometryChecker()
        )
    }

    public func read() async throws -> SystemStatus {
        let policy = try await lockPolicy.currentPolicy()
        let sleepDisabled = try await lidSleep.isSleepDisabled()
        // A file check, not `sudo -n -l`: status is read often, and every denied sudo probe lands in the system log.
        let sudoRuleInstalled = FileManager.default.fileExists(atPath: sudoersRuleURL.path)

        let lockSymbolResolvable: Bool
        do {
            try screenLock.verifyLockSymbol()
            lockSymbolResolvable = true
        } catch {
            Log.lock.error("lock_symbol_unresolvable error=\(ScreenISOError(error).message, privacy: .public)")
            lockSymbolResolvable = false
        }

        let saverInstalled = screenSaverURLs.contains(where: Self.isBundle)
        let communityBundleNames = try communityBundleNames()

        return SystemStatus(
            screenLockPolicy: policy.policy,
            screenLockPolicyRaw: policy.raw,
            sleepDisabled: sleepDisabled,
            sudoRuleInstalled: sudoRuleInstalled,
            lockSymbolResolvable: lockSymbolResolvable,
            touchIDAvailable: biometry.isTouchIDAvailable(),
            screenSaverInstalled: saverInstalled,
            screenSaverSelected: isScreenSaverSelected(communityBundleNames: communityBundleNames),
            communitySaverInstalled: !communityBundleNames.isEmpty
        )
    }

    /// The screen saver choice lives in a private, undocumented store. Searching the raw bytes for the bundle names
    /// survives layout changes; a missing or unreadable store reads as "not selected".
    private func isScreenSaverSelected(communityBundleNames: [String]) -> Bool {
        let store: Data
        do {
            store = try Data(contentsOf: wallpaperStoreURL)
        } catch {
            Log.system.error("wallpaper_store_unreadable error=\(error.localizedDescription, privacy: .public)")
            return false
        }
        let bundleNames = screenSaverURLs.map { $0.deletingPathExtension().lastPathComponent } + communityBundleNames
        return bundleNames.contains { bundleName in
            [String.Encoding.utf8, .utf16BigEndian].contains { encoding in
                guard let needle = bundleName.data(using: encoding) else { return false }
                return store.range(of: needle) != nil
            }
        }
    }

    private static func isBundle(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The `ScreenISO-<id>.saver` bundles the app installed from the community catalog.
    private func communityBundleNames() throws -> [String] {
        guard FileManager.default.fileExists(atPath: screenSaversFolder.path) else { return [] }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: screenSaversFolder.path)
        } catch {
            throw ScreenISOError.fileReadFailed(path: screenSaversFolder.path, message: error.localizedDescription)
        }
        return names.sorted().compactMap { name in
            let url = screenSaversFolder.appendingPathComponent(name, isDirectory: true)
            guard url.pathExtension == "saver", Self.isBundle(url) else { return nil }
            let bundleName = url.deletingPathExtension().lastPathComponent
            return CommunitySaver.id(ofBundleNamed: bundleName) == nil ? nil : bundleName
        }
    }
}
