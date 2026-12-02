import Foundation

/// A screen saver a colleague published in the community repository, `mbilo126/screeniso-savers`. Its CI builds the
/// bundle from the reviewed source and writes this entry; names are derived from `id`, so an entry cannot point
/// outside the user's Screen Savers folder.
public struct CommunitySaver: Codable, Equatable, Identifiable, Sendable {
    public struct Author: Codable, Equatable, Sendable {
        public var name: String
        /// GitHub login of the author, checked by the CI against the author of the pull request.
        public var github: String

        public init(name: String, github: String) {
            self.name = name
            self.github = github
        }
    }

    public static let bundlePrefix = "ScreenISO-"
    public static let identifierPrefix = "it.yellowtech.screeniso.community."
    static let idLength = 3...32

    /// The slug of the saver: its folder in the repository.
    public var id: String
    public var name: String
    public var summary: String
    public var author: Author
    public var version: String
    public var bundleName: String
    public var bundleIdentifier: String
    public var archiveURL: URL
    public var archiveSHA256: String
    public var previewURL: URL
    /// Seconds into the preview video of the frame shown while it does not play.
    public var posterTime: Double
    public var publishedAt: Date
    public var updatedAt: Date

    public init(
        id: String, name: String, summary: String, author: Author, version: String, archiveURL: URL,
        archiveSHA256: String, previewURL: URL, posterTime: Double, publishedAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.author = author
        self.version = version
        self.bundleName = Self.bundleName(for: id)
        self.bundleIdentifier = Self.bundleIdentifier(for: id)
        self.archiveURL = archiveURL
        self.archiveSHA256 = archiveSHA256
        self.previewURL = previewURL
        self.posterTime = posterTime
        self.publishedAt = publishedAt
        self.updatedAt = updatedAt
    }

    public static func bundleName(for id: String) -> String { bundlePrefix + id }

    public static func bundleIdentifier(for id: String) -> String { identifierPrefix + id }

    /// `onde-marine` -> `SIOndeMarineView`: every saver loads into the same process, so class names must not clash.
    public static func principalClass(for id: String) -> String {
        "SI" + id.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined() + "View"
    }

    /// Lowercase ASCII letters and digits in groups joined by single dashes, starting with a letter.
    public static func isValidID(_ id: String) -> Bool {
        guard idLength.contains(id.count), let first = id.first, first.isLowercaseASCIILetter else { return false }
        let groups = id.split(separator: "-", omittingEmptySubsequences: false)
        return groups.allSatisfy { group in
            !group.isEmpty && group.allSatisfy { $0.isLowercaseASCIILetter || ($0.isASCII && $0.isNumber) }
        }
    }

    /// The bundle name of an installed community saver, from its folder name; nil for any other bundle.
    public static func id(ofBundleNamed name: String) -> String? {
        guard name.hasPrefix(bundlePrefix) else { return nil }
        let id = String(name.dropFirst(bundlePrefix.count))
        return isValidID(id) ? id : nil
    }

    public var semanticVersion: SemanticVersion? { SemanticVersion(version) }

    fileprivate func validate(allowsLoopbackHTTP: Bool) throws {
        func reject(_ detail: String) -> ScreenISOError {
            .communityCatalogUnrecognized(detail: "\(id): \(detail)")
        }
        guard Self.isValidID(id) else { throw reject("identificativo non valido") }
        guard bundleName == Self.bundleName(for: id) else { throw reject("bundleName \(bundleName)") }
        guard bundleIdentifier == Self.bundleIdentifier(for: id) else {
            throw reject("bundleIdentifier \(bundleIdentifier)")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw reject("nome vuoto") }
        guard !author.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !author.github.isEmpty else {
            throw reject("autore mancante")
        }
        guard semanticVersion != nil else { throw reject("versione \(version)") }
        guard archiveSHA256.count == 64, archiveSHA256.allSatisfy(\.isLowercaseHexDigit) else {
            throw reject("SHA-256 non valido")
        }
        let allowed = { (url: URL) in
            url.scheme == "https" || (allowsLoopbackHTTP && CommunityCatalog.isLoopbackHTTP(url))
        }
        guard allowed(archiveURL), allowed(previewURL) else { throw reject("URL non HTTPS") }
        guard posterTime.isFinite, posterTime >= 0 else { throw reject("posterTime \(posterTime)") }
    }
}

/// `catalog.json` on the `catalog` branch of the community repository, regenerated by its CI at every merge.
public struct CommunityCatalog: Codable, Equatable, Sendable {
    public static let supportedSchemaVersion = 1
    public static let url = "https://raw.githubusercontent.com/mbilo126/screeniso-savers/catalog/catalog.json"
    /// For whoever maintains the catalog: a copy served on this Mac, to try it before it is published. Only plain
    /// HTTP on the loopback interface is accepted besides HTTPS, and only for a catalog read from there.
    public static let urlOverrideVariable = "SCREENISO_COMMUNITY_CATALOG_URL"
    public static let sizeLimit = 1024 * 1024

    public var schemaVersion: Int
    public var generatedAt: Date
    public var savers: [CommunitySaver]

    public init(schemaVersion: Int = supportedSchemaVersion, generatedAt: Date, savers: [CommunitySaver]) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.savers = savers
    }

    /// The whole catalog is refused when one entry is malformed: the CI writes it, so that is a bug to see.
    public static func configuredURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        environment[urlOverrideVariable].flatMap { $0.isEmpty ? nil : $0 } ?? url
    }

    public static func isLoopbackHTTP(_ url: URL) -> Bool {
        url.scheme == "http" && ["127.0.0.1", "localhost", "::1"].contains(url.host ?? "")
    }

    /// `allowsLoopbackHTTP` is true only for a catalog read from the loopback interface.
    public static func decode(_ data: Data, allowsLoopbackHTTP: Bool = false) throws -> CommunityCatalog {
        let catalog: CommunityCatalog
        do {
            catalog = try decoder().decode(CommunityCatalog.self, from: data)
        } catch {
            throw ScreenISOError.communityCatalogUnrecognized(detail: String(describing: error))
        }
        guard catalog.schemaVersion == supportedSchemaVersion else {
            throw ScreenISOError.communityCatalogUnrecognized(detail: "schemaVersion \(catalog.schemaVersion)")
        }
        for saver in catalog.savers {
            try saver.validate(allowsLoopbackHTTP: allowsLoopbackHTTP)
        }
        guard Set(catalog.savers.map(\.id)).count == catalog.savers.count else {
            throw ScreenISOError.communityCatalogUnrecognized(detail: "identificativi ripetuti")
        }
        return catalog
    }

    public func encoded() throws -> Data {
        try JSONCoding.encoder().encode(self)
    }

    /// GitHub writes its timestamps without fractional seconds, the scripts with milliseconds: both are UTC.
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
        let plain = Date.ISO8601FormatStyle(timeZone: .gmt)
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = (try? precise.parse(value)) ?? (try? plain.parse(value)) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Not an ISO 8601 UTC timestamp: \(value)")
        }
        return decoder
    }
}

extension Character {
    fileprivate var isLowercaseASCIILetter: Bool { ("a"..."z").contains(self) }
    fileprivate var isLowercaseHexDigit: Bool { ("0"..."9").contains(self) || ("a"..."f").contains(self) }
}
