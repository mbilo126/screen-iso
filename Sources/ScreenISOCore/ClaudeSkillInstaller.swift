import Foundation

/// The Claude Code skill shipped with the app, installed in `~/.claude/skills` when the user asks for it: asking
/// Claude Code for a screen saver then leads it to the community repository. Only the skill's own folder is written.
public struct ClaudeSkillInstaller: Sendable {
    public static let skillName = "screeniso-salvaschermo"

    public enum State: Equatable, Sendable {
        /// No `~/.claude`: Claude Code has never run for this user.
        case claudeCodeMissing
        case notInstalled
        /// Different from the copy shipped with this version of the app.
        case outdated
        case installed
    }

    public static var defaultClaudeFolder: URL {
        FileLocations.home.appendingPathComponent(".claude", isDirectory: true)
    }

    private let source: URL
    private let claudeFolder: URL
    private let trash: @Sendable (URL) throws -> Void

    /// `source` is the skill folder, with its `SKILL.md`.
    public init(
        source: URL,
        claudeFolder: URL = ClaudeSkillInstaller.defaultClaudeFolder,
        trash: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) {
        self.source = source
        self.claudeFolder = claudeFolder
        self.trash = trash
    }

    public var destination: URL {
        claudeFolder.appendingPathComponent("skills/\(Self.skillName)", isDirectory: true)
    }

    public func state() -> State {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: claudeFolder.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else {
            return .claudeCodeMissing
        }
        guard FileManager.default.fileExists(atPath: destination.path) else { return .notInstalled }
        return FileManager.default.contentsEqual(atPath: source.path, andPath: destination.path)
            ? .installed : .outdated
    }

    /// Puts the shipped skill in place of any other copy.
    public func install() throws {
        guard state() != .claudeCodeMissing else { throw ScreenISOError.claudeCodeMissing }
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("SKILL.md").path) else {
            throw ScreenISOError.fileReadFailed(path: source.path, message: "SKILL.md mancante")
        }
        let replaced = try StagedCopy.place(source, at: destination)
        Log.system.info("claude_skill_installed path=\(destination.path, privacy: .public) replaced=\(replaced)")
    }

    /// Moves the skill to the Trash, where it can still be recovered.
    public func remove() throws {
        guard FileManager.default.fileExists(atPath: destination.path) else { return }
        do {
            try trash(destination)
        } catch {
            throw ScreenISOError.fileWriteFailed(path: destination.path, message: error.localizedDescription)
        }
        Log.system.info("claude_skill_removed path=\(destination.path, privacy: .public)")
    }
}
