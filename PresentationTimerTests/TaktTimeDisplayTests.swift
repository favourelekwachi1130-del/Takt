import XCTest
@testable import PresentationTimer

final class TaktTimeDisplayTests: XCTestCase {
    func testCountdownKeepsTheCurrentSecondUntilItEnds() {
        XCTAssertEqual(TaktTimeDisplay.countdownSeconds(120), 120)
        XCTAssertEqual(TaktTimeDisplay.countdownSeconds(119.01), 120)
        XCTAssertEqual(TaktTimeDisplay.countdownSeconds(118.95), 119)
        XCTAssertEqual(TaktTimeDisplay.countdownSeconds(0.2), 1)
        XCTAssertEqual(TaktTimeDisplay.countdownSeconds(0), 0)
    }

    func testLateSampleDoesNotSkipADisplayedSecond() {
        // Old truncation: Int(118.95) == 118 → "1:58", skipping "1:59".
        XCTAssertEqual(TaktTimeDisplay.clock(118.95), "1:59")
        XCTAssertEqual(TaktTimeDisplay.clock(120), "2:00")
    }

    func testRingProgressMatchesRemaining() {
        XCTAssertEqual(TaktTimeDisplay.progress(remaining: 60, duration: 120), 0.5, accuracy: 0.0001)
        XCTAssertEqual(TaktTimeDisplay.progress(remaining: 0, duration: 120), 1, accuracy: 0.0001)
        XCTAssertEqual(TaktTimeDisplay.progress(remaining: 120, duration: 120), 0, accuracy: 0.0001)
    }

    func testTalkRemainingIncludesLaterSegments() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let engine = TimerEngine(nowProvider: { clock.now })
        engine.loadPreset(
            Preset(
                name: "T",
                segments: [
                    Segment(title: "A", durationSeconds: 10),
                    Segment(title: "B", durationSeconds: 20)
                ]
            )
        )
        engine.start()
        clock.advance(4)
        _ = engine.tick(now: clock.now)
        XCTAssertEqual(engine.remainingInSegment, 6, accuracy: 0.001)
        XCTAssertEqual(engine.remainingInTalk, 26, accuracy: 0.001)
        XCTAssertEqual(engine.progressInTalk, 4.0 / 30.0, accuracy: 0.001)
    }

    func testSegmentAdvanceKeepsTheTickClock() {
        let clock = ManualClock(Date(timeIntervalSince1970: 2_000))
        let engine = TimerEngine(nowProvider: { clock.now })
        engine.loadPreset(
            Preset(
                name: "T",
                segments: [
                    Segment(title: "A", durationSeconds: 10),
                    Segment(title: "B", durationSeconds: 20)
                ]
            )
        )
        engine.start()
        clock.advance(12)
        _ = engine.tick(now: clock.now)
        XCTAssertEqual(engine.currentSegmentIndex, 1)
        XCTAssertEqual(engine.elapsedInCurrentSegment, 2, accuracy: 0.001)

        clock.advance(3)
        _ = engine.tick(now: clock.now)
        XCTAssertEqual(engine.elapsedInCurrentSegment, 5, accuracy: 0.001)
        XCTAssertEqual(engine.remainingInSegment, 15, accuracy: 0.001)
    }
}

private final class ManualClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}
