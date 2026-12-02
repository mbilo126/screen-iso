import Foundation

/// Puts a folder in place in one step. It is copied next to its destination under a hidden name and then swapped in,
/// so whoever reads the destination never sees half a copy: macOS lists every `.saver` it finds, Claude Code every
/// skill.
public enum StagedCopy {
    /// Returns true when an older copy was replaced.
    @discardableResult
    public static func place(_ source: URL, at destination: URL) throws -> Bool {
        let folder = destination.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString)")
        let replacing = FileManager.default.fileExists(atPath: destination.path)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: staged)
            if replacing {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: destination)
            }
        } catch {
            removeLeftover(staged)
            throw ScreenISOError.fileWriteFailed(path: destination.path, message: error.localizedDescription)
        }
        return replacing
    }

    /// A leftover only takes space under a hidden name: failing to remove it is logged, not raised over the error
    /// that caused it.
    static func removeLeftover(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Log.system.error(
                "staged_copy_cleanup_failed path=\(url.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
