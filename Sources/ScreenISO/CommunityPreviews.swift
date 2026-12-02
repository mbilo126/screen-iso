import Foundation
import ScreenISOCore

/// Keeps the preview videos of the community savers in the user's Caches folder, one file per version: the panel
/// shows them again without downloading, and offline.
struct CommunityPreviewCache: Sendable {
    static let limit = 15 * 1024 * 1024

    var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/ScreenISO/Previews", isDirectory: true)
    var fetcher: any HTTPFetching = URLSessionFetcher()

    func file(id: String, version: String) -> URL {
        folder.appendingPathComponent("\(id)-\(version).mp4")
    }

    /// Nil when that version was never downloaded.
    func cachedURL(id: String, version: String) -> URL? {
        let url = file(id: id, version: version)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localURL(for saver: CommunitySaver) async throws -> URL {
        if let cached = cachedURL(id: saver.id, version: saver.version) { return cached }
        let data = try await fetcher.data(from: saver.previewURL, limit: Self.limit)
        let url = file(id: saver.id, version: saver.version)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ScreenISOError.fileWriteFailed(path: url.path, message: error.localizedDescription)
        }
        return url
    }
}
