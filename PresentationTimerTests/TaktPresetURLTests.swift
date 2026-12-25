import XCTest
@testable import PresentationTimer

final class TaktPresetURLTests: XCTestCase {
    /// Whole-second timestamp: the shared JSON coders use ISO-8601 without fractional seconds.
    private func makePreset(name: String = "Keynote") -> Preset {
        Preset(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            name: name,
            segments: [
                Segment(
                    id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
                    title: "Intro — ünïcode ✓",
                    durationSeconds: 120,
                    speakerNote: "Welcome the room"
                ),
                Segment(title: "Demo", durationSeconds: 45.5)
            ],
            createdAt: Date(timeIntervalSince1970: 1_761_849_600)
        )
    }

    private func payloadParameter(from url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "p" })?
            .value
    }

    // MARK: - Share URL shape

    func testShareURLIsCanonicalHTTPSImportLink() throws {
        let url = try TaktPresetURL.shareURL(for: makePreset())
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "takt-it.com")
        XCTAssertEqual(url.path, "/import")
        XCTAssertNotNil(payloadParameter(from: url))
    }

    func testShareURLPayloadUsesBase64URLAlphabet() throws {
        let url = try TaktPresetURL.shareURL(for: makePreset())
        let p = try XCTUnwrap(payloadParameter(from: url))
        XCTAssertFalse(p.isEmpty)
        XCTAssertNil(p.range(of: "[^A-Za-z0-9\\-_]", options: .regularExpression), "payload must stay URL-safe unencoded")
    }

    // MARK: - Round trips

    func testHTTPSRoundTripRestoresPreset() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.shareURL(for: preset)
        XCTAssertEqual(try TaktPresetURL.importPreset(from: url), preset)
    }

    func testLegacyDeepLinkRoundTripRestoresPreset() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.legacyDeepLinkURL(for: preset)
        XCTAssertEqual(url.scheme, "takt")
        XCTAssertEqual(url.host, "import")
        XCTAssertEqual(try TaktPresetURL.importPreset(from: url), preset)
    }

    func testTinyPresetRoundTripNeedsBase64Padding() throws {
        let preset = Preset(
            name: "S",
            segments: [Segment(title: "A", durationSeconds: 5)],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let url = try TaktPresetURL.shareURL(for: preset)
        XCTAssertEqual(try TaktPresetURL.importPreset(from: url), preset)
    }

    func testWWWHostIsAccepted() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.shareURL(for: preset)
        var components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        components.host = "www.takt-it.com"
        XCTAssertEqual(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)), preset)
    }

    func testLegacyHTTPSHostIsAccepted() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.shareURL(for: preset)
        var components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        components.host = "takt-app.org"
        XCTAssertEqual(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)), preset)
        components.host = "www.takt-app.org"
        XCTAssertEqual(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)), preset)
    }

    func testTrailingSlashImportPathIsAccepted() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.shareURL(for: preset)
        var components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        components.path = "/import/"
        XCTAssertEqual(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)), preset)
    }

    // MARK: - Rejection

    func testHTTPImportURLIsRejected() throws {
        let preset = makePreset()
        let url = try TaktPresetURL.shareURL(for: preset)
        var components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        components.scheme = "http"
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)))
        components.host = "www.takt-it.com"
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)))
        components.host = "takt-app.org"
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)))
    }

    func testUnrelatedHostIsRejected() throws {
        let url = try TaktPresetURL.shareURL(for: makePreset())
        var components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        components.host = "evil.example.com"
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: try XCTUnwrap(components.url)))
    }

    func testUnrelatedPathIsRejected() throws {
        let preset = makePreset()
        let p = try XCTUnwrap(payloadParameter(from: try TaktPresetURL.shareURL(for: preset)))
        let url = try XCTUnwrap(URL(string: "https://takt-it.com/other?p=\(p)"))
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: url))
    }

    func testMissingPayloadParameterIsRejected() {
        let url = URL(string: "https://takt-it.com/import")!
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: url))
    }

    func testCorruptedBase64PayloadIsRejected() throws {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "takt-it.com"
        components.path = "/import"
        components.queryItems = [URLQueryItem(name: "p", value: "***not-base64***")]
        let url = try XCTUnwrap(components.url)
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: url))
    }

    func testValidBase64ButNotAPresetIsRejected() {
        let json = Data(#"{"hello":"world"}"#.utf8)
        let p = json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let url = URL(string: "https://takt-it.com/import?p=\(p)")!
        XCTAssertThrowsError(try TaktPresetURL.importPreset(from: url))
    }
}
