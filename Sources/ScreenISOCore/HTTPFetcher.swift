import Foundation

public protocol HTTPFetching: Sendable {
    /// The body of a 200 response. A longer body than `limit` bytes is a failure.
    func data(from url: URL, limit: Int) async throws -> Data
}

/// Plain HTTPS GET with no user data: no cookies and no cache left on disk.
public struct URLSessionFetcher: HTTPFetching {
    public static let userAgent = "ScreenISO"

    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 30) {
        self.timeout = timeout
    }

    public func data(from url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ScreenISOError.downloadFailed(url: url.absoluteString, message: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ScreenISOError.downloadFailed(url: url.absoluteString, message: "risposta non HTTP")
        }
        guard http.statusCode == 200 else {
            throw ScreenISOError.downloadFailed(url: url.absoluteString, message: "HTTP \(http.statusCode)")
        }
        guard data.count <= limit else {
            throw ScreenISOError.downloadFailed(url: url.absoluteString, message: "più di \(limit) byte")
        }
        return data
    }
}
