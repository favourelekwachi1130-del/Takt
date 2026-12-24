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

    func testRecordedSampleIsTheOnlyClockFace() {
        let clock = ManualClock(Date(timeIntervalSince1970: 3_000))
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
        clock.advance(4.2)
        let record = engine.recordTiming(at: clock.now)
        XCTAssertEqual(record.sampledAt, clock.now)
        XCTAssertEqual(record.remainingInSegment, 5.8, accuracy: 0.001)
        XCTAssertEqual(record.displaySegmentSeconds, 6)
        XCTAssertEqual(record.segmentClock, "0:06")
        XCTAssertEqual(record.displayTalkSeconds, 26)
        XCTAssertEqual(record.segmentEndDate, clock.now.addingTimeInterval(5.8))
        XCTAssertEqual(engine.recordedTiming, record)
    }

    func testCompletedSessionTimeDoesNotKeepGrowing() {
        let clock = ManualClock(Date(timeIntervalSince1970: 4_000))
        let engine = TimerEngine(nowProvider: { clock.now })
        engine.loadPreset(Preset(name: "T", segments: [Segment(title: "A", durationSeconds: 5)]))
        engine.start()
        clock.advance(5)
        _ = engine.tick(now: clock.now)
        XCTAssertEqual(engine.runState, .completed)
        let frozen = engine.sessionWallElapsed()
        clock.advance(30)
        XCTAssertEqual(engine.sessionWallElapsed(), frozen)
    }

    func testElapsedClockUsesNearestSecond() {
        XCTAssertEqual(TaktTimeDisplay.elapsedClock(10.4), "0:10")
        XCTAssertEqual(TaktTimeDisplay.elapsedClock(10.6), "0:11")
        XCTAssertEqual(TaktTimeDisplay.deltaClock(-1.6), "-0:02")
    }

    func testCountdownIntervalEndsAtTheSegmentEndDate() {
        let end = Date(timeIntervalSince1970: 5_000)
        let interval = TaktTimeDisplay.countdownInterval(
            endDate: end,
            durationSeconds: 90,
            remainingSeconds: 52
        )
        XCTAssertEqual(interval.upperBound, end)
        XCTAssertEqual(interval.lowerBound, end.addingTimeInterval(-90))
    }

    func testCountdownIntervalUsesRemainingWhenDurationIsMissing() {
        let end = Date(timeIntervalSince1970: 8_000)
        let interval = TaktTimeDisplay.countdownInterval(
            endDate: end,
            durationSeconds: 0,
            remainingSeconds: 40
        )
        XCTAssertEqual(interval.lowerBound, end.addingTimeInterval(-40))
        XCTAssertEqual(interval.upperBound, end)
    }

    func testTalkRecapNamesTheSegmentThatDriftedMost() {
        let line = TaktTalkRecap.paceLine(
            plannedTotal: 1800,
            wallSeconds: 1834,
            segments: [
                .init(title: "Intro", plannedSeconds: 120, actualSeconds: 118),
                .init(title: "Closing", plannedSeconds: 90, actualSeconds: 112)
            ]
        )
        XCTAssertTrue(line.contains("0:34 over"))
        XCTAssertTrue(line.contains("planned 30:00"))
        XCTAssertTrue(line.contains("Closing ran 0:22 over"))
        XCTAssertFalse(line.contains("Intro"))
    }

    func testTalkRecapStaysQuietWhenEverySegmentIsOnPlan() {
        let line = TaktTalkRecap.paceLine(
            plannedTotal: 180,
            wallSeconds: 181,
            segments: [
                .init(title: "Intro", plannedSeconds: 90, actualSeconds: 90),
                .init(title: "Close", plannedSeconds: 90, actualSeconds: 91)
            ]
        )
        XCTAssertEqual(line, "On plan · planned 3:00")
    }
}

private final class ManualClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}
