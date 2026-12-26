import XCTest
@testable import PresentationTimer

final class TaktLiveSessionTests: XCTestCase {
    func testTalkAndMeetingLiveURLsRoundTrip() {
        XCTAssertEqual(TaktLiveSessionURL.destination(from: TaktLiveSessionURL.talk), .talk)
        XCTAssertEqual(TaktLiveSessionURL.destination(from: TaktLiveSessionURL.meeting), .meeting)
        XCTAssertEqual(TaktLiveSessionURL.talk.absoluteString, "takt://live/talk")
        XCTAssertEqual(TaktLiveSessionURL.meeting.absoluteString, "takt://live/meeting")
    }

    func testPresetImportLinksAreNotLiveSessionLinks() throws {
        let preset = Preset(name: "Keynote", segments: [Segment(title: "Intro", durationSeconds: 60)])
        let url = try TaktPresetURL.legacyDeepLinkURL(for: preset)
        XCTAssertNil(TaktLiveSessionURL.destination(from: url))
    }

    func testUnknownLivePathIsIgnored() {
        XCTAssertNil(TaktLiveSessionURL.destination(from: URL(string: "takt://live/settings")!))
        XCTAssertNil(TaktLiveSessionURL.destination(from: URL(string: "https://takt-it.com/live/talk")!))
    }

    func testIslandConversionStaysInsideLiveActivityLimit() {
        XCTAssertGreaterThan(TaktIslandCraft.conversionHoldMilliseconds, 80)
        XCTAssertLessThan(TaktIslandCraft.conversionHoldMilliseconds, 220)
        XCTAssertGreaterThan(TaktIslandCraft.conversionDuration, 0.24)
        XCTAssertLessThan(TaktIslandCraft.conversionDuration, 0.5)
        XCTAssertLessThan(TaktIslandCraft.conversionTotalDuration, 2)
        XCTAssertEqual(TaktIslandCraft.compactMarkSize, 22)
        XCTAssertLessThanOrEqual(TaktIslandCraft.limitedMarkSize, 28)
        XCTAssertLessThanOrEqual(TaktIslandCraft.minimalMarkSize, 28)
        XCTAssertLessThan(TaktIslandCraft.limitedTimerWidth, TaktIslandCraft.compactTimerWidth)
        XCTAssertLessThan(TaktIslandCraft.limitedTimerWidth, TaktIslandCraft.meetingTimerWidth)
        XCTAssertLessThanOrEqual(TaktIslandCraft.limitedTimerWidth, 32)
    }
}
