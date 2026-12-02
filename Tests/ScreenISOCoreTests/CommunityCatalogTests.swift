import Foundation
import Testing

@testable import ScreenISOCore

enum CommunityFixtures {
    static let sha = String(repeating: "ab", count: 32)
    static let date = Date(timeIntervalSince1970: 1_795_449_600)

    static func saver(
        id: String = "onde", version: String = "1.0.0", sha256: String = sha, published: Date = date
    ) -> CommunitySaver {
        CommunitySaver(
            id: id, name: "Onde \(id)", summary: "Onde che passano.",
            author: .init(name: "Luca Rossi", github: "lrossi"), version: version,
            archiveURL: URL(
                string: "https://github.com/mbilo126/screeniso-savers/releases/download/\(id)-v\(version)/a.zip")!,
            archiveSHA256: sha256,
            previewURL: URL(
                string: "https://github.com/mbilo126/screeniso-savers/releases/download/\(id)-v\(version)/p.mp4")!,
            posterTime: 2, publishedAt: published, updatedAt: published)
    }

    static func catalogJSON(_ savers: [CommunitySaver]) throws -> Data {
        try CommunityCatalog(generatedAt: date, savers: savers).encoded()
    }

    /// The catalog as JSON objects, to break one field at a time.
    static func catalogObject(_ savers: [CommunitySaver]) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: catalogJSON(savers)) as? [String: Any])
    }
}

@Suite("Community catalog")
struct CommunityCatalogTests {
    @Test("a catalog written by the CI decodes as it was encoded")
    func roundTrip() throws {
        let savers = [CommunityFixtures.saver(id: "onde"), CommunityFixtures.saver(id: "campo-stelle")]
        let catalog = try CommunityCatalog.decode(try CommunityFixtures.catalogJSON(savers))
        #expect(catalog.savers == savers)
        #expect(catalog.savers[1].bundleName == "ScreenISO-campo-stelle")
        #expect(catalog.savers[1].bundleIdentifier == "it.yellowtech.screeniso.community.campo-stelle")
    }

    @Test("timestamps from GitHub, without milliseconds, are read as UTC")
    func plainTimestamps() throws {
        var object = try CommunityFixtures.catalogObject([CommunityFixtures.saver()])
        object["generatedAt"] = "2026-12-02T10:00:00Z"
        var entry = try #require((object["savers"] as? [[String: Any]])?.first)
        entry["publishedAt"] = "2026-11-30T08:15:00Z"
        object["savers"] = [entry]
        let catalog = try CommunityCatalog.decode(try JSONSerialization.data(withJSONObject: object))
        #expect(catalog.savers[0].publishedAt == Date(timeIntervalSince1970: 1_796_026_500))
    }

    @Test(
        "an entry that does not follow the naming rules refuses the whole catalog",
        arguments: [
            ("id", #""Onde""#),
            ("id", #""a""#),
            ("id", #""onde--marine""#),
            ("id", #""../onde""#),
            ("bundleName", #""ScreenISO-altro""#),
            ("bundleName", #""../../Library/LaunchAgents/x""#),
            ("bundleIdentifier", #""it.yellowtech.screeniso.saver""#),
            ("version", #""1.0""#),
            ("archiveSHA256", #""abab""#),
            ("archiveSHA256", "\"" + String(repeating: "AB", count: 32) + "\""),
            ("archiveURL", #""http://github.com/a.zip""#),
            ("previewURL", #""file:///etc/hosts""#),
            ("name", #""  ""#),
            ("posterTime", "-1"),
        ]
    )
    func invalidEntry(_ key: String, _ json: String) throws {
        var object = try CommunityFixtures.catalogObject([CommunityFixtures.saver()])
        var entry = try #require((object["savers"] as? [[String: Any]])?.first)
        entry[key] = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        object["savers"] = [entry]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect {
            try CommunityCatalog.decode(data)
        } throws: { error in
            (error as? ScreenISOError)?.code == "community_catalog_unrecognized"
        }
    }

    @Test("an unknown schema version and repeated ids are refused")
    func schemaAndDuplicates() throws {
        var object = try CommunityFixtures.catalogObject([CommunityFixtures.saver()])
        object["schemaVersion"] = 2
        #expect(throws: ScreenISOError.communityCatalogUnrecognized(detail: "schemaVersion 2")) {
            try CommunityCatalog.decode(try JSONSerialization.data(withJSONObject: object))
        }
        let twice = try CommunityFixtures.catalogJSON([CommunityFixtures.saver(), CommunityFixtures.saver()])
        #expect(throws: ScreenISOError.communityCatalogUnrecognized(detail: "identificativi ripetuti")) {
            try CommunityCatalog.decode(twice)
        }
    }

    @Test("plain HTTP is accepted only on the loopback interface, and only when the catalog itself came from there")
    func loopback() throws {
        var local = CommunityFixtures.saver()
        local.archiveURL = URL(string: "http://127.0.0.1:8765/onde/ScreenISO-onde.zip")!
        local.previewURL = URL(string: "http://localhost:8765/onde/onde.mp4")!
        let data = try CommunityFixtures.catalogJSON([local])
        #expect(try CommunityCatalog.decode(data, allowsLoopbackHTTP: true).savers == [local])
        #expect(throws: ScreenISOError.communityCatalogUnrecognized(detail: "onde: URL non HTTPS")) {
            try CommunityCatalog.decode(data)
        }
        var remote = local
        remote.archiveURL = URL(string: "http://example.com/onde.zip")!
        #expect(throws: ScreenISOError.communityCatalogUnrecognized(detail: "onde: URL non HTTPS")) {
            try CommunityCatalog.decode(try CommunityFixtures.catalogJSON([remote]), allowsLoopbackHTTP: true)
        }
        #expect(CommunityCatalog.isLoopbackHTTP(URL(string: "http://127.0.0.1:8765/catalog.json")!))
        #expect(!CommunityCatalog.isLoopbackHTTP(URL(string: "https://127.0.0.1/catalog.json")!))
        #expect(!CommunityCatalog.isLoopbackHTTP(URL(string: "http://127.0.0.1.example.com/catalog.json")!))
    }

    @Test("the catalog address can be pointed elsewhere only by the environment")
    func override() {
        #expect(CommunityCatalog.configuredURL(environment: [:]) == CommunityCatalog.url)
        #expect(
            CommunityCatalog.configuredURL(environment: [CommunityCatalog.urlOverrideVariable: ""])
                == CommunityCatalog.url)
        #expect(
            CommunityCatalog.configuredURL(environment: [
                CommunityCatalog.urlOverrideVariable: "http://127.0.0.1:1/c.json"
            ])
                == "http://127.0.0.1:1/c.json")
    }

    @Test("text that is not JSON is refused with the catalog code")
    func notJSON() {
        #expect {
            try CommunityCatalog.decode(Data("<html>".utf8))
        } throws: { error in
            (error as? ScreenISOError)?.code == "community_catalog_unrecognized"
        }
    }

    @Test(
        "ids",
        arguments: [
            ("onde", true), ("onde-marine", true), ("a1-b2", true), ("on", false), ("1onde", false),
            ("onde-", false), ("-onde", false), ("onde_marine", false), ("ondé", false),
            (String(repeating: "a", count: 33), false),
        ])
    func ids(_ id: String, _ valid: Bool) {
        #expect(CommunitySaver.isValidID(id) == valid)
    }

    @Test("names derived from the id")
    func names() {
        #expect(CommunitySaver.principalClass(for: "onde-marine") == "SIOndeMarineView")
        #expect(CommunitySaver.principalClass(for: "a1-b2") == "SIA1B2View")
        #expect(CommunitySaver.id(ofBundleNamed: "ScreenISO-onde") == "onde")
        #expect(CommunitySaver.id(ofBundleNamed: "ScreenISOSaver") == nil)
        #expect(CommunitySaver.id(ofBundleNamed: "ScreenISO-Onde") == nil)
    }
}
