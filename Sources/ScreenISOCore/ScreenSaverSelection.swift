import Foundation

public protocol ScreenSaverSelecting: Sendable {
    /// The `.saver` bundle macOS starts. Nil when it starts something else, or different things on each display.
    func selected() throws -> URL?
    /// Makes `saver` the one macOS starts, on every display and space.
    func select(_ saver: URL) async throws
}

/// Chooses the screen saver in the private wallpaper store: macOS has no API for it. The store is copied before it is
/// changed, only the screen saver entries are replaced, and the choice is read back after `WallpaperAgent`, which owns
/// the file, has restarted. A store that does not look like the known one is left untouched.
public struct WallpaperStoreSelector: ScreenSaverSelecting {
    public static let agentName = "WallpaperAgent"
    public static let pkillPath = "/usr/bin/pkill"
    static let saverProvider = "com.apple.wallpaper.choice.screen-saver"

    public static var defaultBackupURL: URL {
        FileLocations.home.appendingPathComponent("Library/Application Support/ScreenISO/wallpaper-store-backup.plist")
    }

    private let storeURL: URL
    private let backupURL: URL
    private let runner: any CommandRunning
    private let userID: uid_t
    private let now: @Sendable () -> Date
    private let settle: @Sendable () async throws -> Void

    /// `settle` waits for the restarted agent: it can still write its own state back over the new choice.
    public init(
        storeURL: URL = SystemStatusReader.defaultWallpaperStoreURL,
        backupURL: URL = WallpaperStoreSelector.defaultBackupURL,
        runner: any CommandRunning = ProcessCommandRunner(),
        userID: uid_t = getuid(),
        now: @escaping @Sendable () -> Date = { Date() },
        settle: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }
    ) {
        self.storeURL = storeURL
        self.backupURL = backupURL
        self.runner = runner
        self.userID = userID
        self.now = now
        self.settle = settle
    }

    public func selected() throws -> URL? {
        let store = try Self.decode(try read())
        // The entry for all spaces and displays wins; without it every display has its own.
        let shared = (store["AllSpacesAndDisplays"] as? [String: Any]).flatMap { Self.idle(of: $0) }
        let entries = shared.map { [$0] } ?? Self.entries(in: store).compactMap { Self.idle(of: $0) }
        let savers = Set(try entries.map { try Self.saver(of: $0) })
        guard savers.count == 1, let saver = savers.first else { return nil }
        return saver
    }

    public func select(_ saver: URL) async throws {
        let original = try read()
        let updated = try Self.replacingSaver(in: Self.decode(original), with: saver, now: now())
        try write(original, to: backupURL)
        try write(updated, to: storeURL)
        try await restartAgent()
        try await settle()
        guard try selected() == Self.normalized(saver) else {
            Log.system.error("screen_saver_selection_not_applied saver=\(saver.lastPathComponent, privacy: .public)")
            throw ScreenISOError.screenSaverSelectionNotApplied
        }
        Log.system.info("screen_saver_selected saver=\(saver.lastPathComponent, privacy: .public)")
    }

    // MARK: - Store format

    private static func decode(_ data: Data) throws -> [String: Any] {
        let value: Any
        do {
            value = try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw ScreenISOError.screenSaverStoreUnrecognized(detail: error.localizedDescription)
        }
        guard let store = value as? [String: Any] else {
            throw ScreenISOError.screenSaverStoreUnrecognized(detail: "the root is not a dictionary")
        }
        return store
    }

    /// The dictionaries that hold a choice, at any depth: they carry a `Type` next to `Idle`, `Desktop` or `Linked`.
    private static func isEntry(_ dictionary: [String: Any]) -> Bool {
        dictionary["Type"] is String && ["Idle", "Desktop", "Linked"].contains { dictionary[$0] != nil }
    }

    private static func entries(in dictionary: [String: Any]) -> [[String: Any]] {
        isEntry(dictionary)
            ? [dictionary]
            : dictionary.values.compactMap { $0 as? [String: Any] }.flatMap { entries(in: $0) }
    }

    /// `Linked` is one choice used both as wallpaper and as screen saver.
    private static func idle(of entry: [String: Any]) -> [String: Any]? {
        (entry["Idle"] ?? entry["Linked"]) as? [String: Any]
    }

    /// Nil when the choice is not a `.saver` bundle, such as a video of the system.
    private static func saver(of idle: [String: Any]) throws -> URL? {
        guard let content = idle["Content"] as? [String: Any],
            let choices = content["Choices"] as? [[String: Any]], choices.count == 1,
            let choice = choices.first, choice["Provider"] as? String == saverProvider
        else {
            return nil
        }
        guard let data = choice["Configuration"] as? Data,
            let module = try decode(data)["module"] as? [String: Any],
            let relative = module["relative"] as? String, let url = URL(string: relative)
        else {
            throw ScreenISOError.screenSaverStoreUnrecognized(detail: "a screen saver entry has no module")
        }
        return normalized(url)
    }

    /// The store writes the path of a bundle without the trailing slash of a directory.
    private static func normalized(_ url: URL) -> URL {
        URL(fileURLWithPath: url.path, isDirectory: false)
    }

    static func replacingSaver(in store: [String: Any], with saver: URL, now: Date) throws -> Data {
        let idle = try idleChoice(of: saver, now: now)
        var replaced = 0
        let updated = replacing(in: store, idle: idle, replaced: &replaced)
        guard replaced > 0 else {
            throw ScreenISOError.screenSaverStoreUnrecognized(detail: "no screen saver entry")
        }
        return try encode(updated)
    }

    private static func replacing(in dictionary: [String: Any], idle: [String: Any], replaced: inout Int)
        -> [String: Any]
    {
        var result = dictionary
        guard isEntry(dictionary) else {
            for (key, value) in dictionary {
                guard let child = value as? [String: Any] else { continue }
                result[key] = replacing(in: child, idle: idle, replaced: &replaced)
            }
            return result
        }
        if let linked = dictionary["Linked"] {
            // The wallpaper keeps the choice the two had in common.
            result["Linked"] = nil
            result["Desktop"] = linked
            result["Type"] = "individual"
        } else if dictionary["Idle"] == nil {
            return dictionary
        }
        result["Idle"] = idle
        replaced += 1
        return result
    }

    private static func idleChoice(of saver: URL, now: Date) throws -> [String: Any] {
        let url = normalized(saver).absoluteString
        let choice: [String: Any] = [
            "Provider": saverProvider,
            "Files": [Any](),
            "Configuration": try encode(["module": ["relative": url]]),
        ]
        return [
            "LastSet": now,
            "LastUse": now,
            "Content": [
                "Choices": [choice],
                "Shuffle": "$null",
                "EncodedOptionValues": try encode(["values": [String: Any]()]),
            ] as [String: Any],
        ]
    }

    private static func encode(_ value: [String: Any]) throws -> Data {
        do {
            return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        } catch {
            throw ScreenISOError.screenSaverStoreUnrecognized(detail: error.localizedDescription)
        }
    }

    // MARK: - Effects

    private func read() throws -> Data {
        do {
            return try Data(contentsOf: storeURL)
        } catch {
            throw ScreenISOError.fileReadFailed(path: storeURL.path, message: error.localizedDescription)
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ScreenISOError.fileWriteFailed(path: url.path, message: error.localizedDescription)
        }
    }

    private func restartAgent() async throws {
        let output = try await runner.run(Self.pkillPath, arguments: ["-U", String(userID), "-x", Self.agentName])
        // pkill exits with 1 when no process matched: launchd starts the agent with the new store.
        guard output.exitCode == 0 || output.exitCode == 1 else {
            throw ScreenISOError.commandFailed(
                executable: Self.pkillPath, exitCode: output.exitCode, stderr: output.stderr)
        }
    }
}
