import XCTest
@testable import PresentationTimer

/// Live Activity sync: push when the displayed second or semantic state changes,
/// and heartbeat if a push was missed (see `TaktWidgetSyncService`).
@MainActor
final class TaktWidgetSyncTests: XCTestCase {
    private func fingerprint(
        segmentIndex: Int = 0,
        remainingSeconds: Int = 90,
        isPaused: Bool = false,
        runState: TimerRunState = .running
    ) -> TaktWidgetSyncService.PushFingerprint {
        TaktWidgetSyncService.PushFingerprint(
            presetName: "Keynote",
            segmentIndex: segmentIndex,
            segmentCount: 3,
            segmentTitle: "Intro",
            remainingSeconds: remainingSeconds,
            isPaused: isPaused,
            runState: runState,
            accentPaletteRaw: "tangerine"
        )
    }

    func testFirstSyncAlwaysPushes() {
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: fingerprint(),
                lastFingerprint: nil,
                lastPushAt: .distantPast,
                now: Date()
            )
        )
    }

    func testUnchangedStateWithinSafetyIntervalSkipsPush() {
        let now = Date()
        let f = fingerprint()
        XCTAssertFalse(
            TaktWidgetSyncService.shouldPush(
                fingerprint: f,
                lastFingerprint: f,
                lastPushAt: now.addingTimeInterval(-2),
                now: now
            )
        )
    }

    func testUnchangedStateAfterSafetyIntervalPushes() {
        let now = Date()
        let f = fingerprint()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: f,
                lastFingerprint: f,
                lastPushAt: now.addingTimeInterval(-TaktWidgetSyncService.safetyRepushInterval - 1),
                now: now
            )
        )
    }

    func testDisplayedSecondChangePushesImmediately() {
        let now = Date()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: fingerprint(remainingSeconds: 89),
                lastFingerprint: fingerprint(remainingSeconds: 90),
                lastPushAt: now.addingTimeInterval(-1),
                now: now
            )
        )
    }

    func testSegmentTransitionPushesImmediately() {
        let now = Date()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: fingerprint(segmentIndex: 1),
                lastFingerprint: fingerprint(segmentIndex: 0),
                lastPushAt: now.addingTimeInterval(-1),
                now: now
            )
        )
    }

    func testPauseTogglePushesImmediately() {
        let now = Date()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: fingerprint(isPaused: true),
                lastFingerprint: fingerprint(isPaused: false),
                lastPushAt: now.addingTimeInterval(-1),
                now: now
            )
        )
    }

    func testCompletionPushesImmediately() {
        let now = Date()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: fingerprint(runState: .completed),
                lastFingerprint: fingerprint(runState: .running),
                lastPushAt: now.addingTimeInterval(-1),
                now: now
            )
        )
    }

    func testLiveActivityGoesStaleWhenTheSegmentEnds() {
        let updated = Date(timeIntervalSince1970: 1_000)
        let segmentEnd = updated.addingTimeInterval(90)
        let talkEnd = updated.addingTimeInterval(390)
        let stale = TaktWidgetSyncService.liveActivityStaleDate(
            talkEndDate: talkEnd,
            segmentEndDate: segmentEnd,
            updatedAt: updated
        )
        XCTAssertEqual(stale, segmentEnd.addingTimeInterval(TaktWidgetSyncService.liveActivityStaleGrace))
    }

    func testPausedLiveActivityDoesNotGoStaleAtTheOldSegmentEnd() {
        let updated = Date(timeIntervalSince1970: 1_000)
        let segmentEnd = updated.addingTimeInterval(30)
        let stale = TaktWidgetSyncService.liveActivityStaleDate(
            talkEndDate: segmentEnd,
            segmentEndDate: segmentEnd,
            updatedAt: updated,
            isPaused: true
        )
        XCTAssertGreaterThan(stale.timeIntervalSince(updated), 3600)
    }

    func testLiveActivityStateDecodesLegacyPayloadWithoutTalkFields() throws {
        let json = """
        {"segmentTitle":"Intro","remainingSeconds":54,"segmentEndDate":0,"segmentIndex":0,"segmentCount":3,"isPaused":false}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(TaktTimerAttributes.ContentState.self, from: json)
        XCTAssertEqual(state.segmentTitle, "Intro")
        XCTAssertEqual(state.talkRemainingSeconds, 54)
        XCTAssertEqual(state.segmentDurationSeconds, 0)
        XCTAssertEqual(state.talkEndDate, state.segmentEndDate)
        XCTAssertEqual(state.accentPaletteRaw, "tangerine")
    }

    func testLiveActivityStateKeepsAccentPalette() throws {
        let json = """
        {"segmentTitle":"Intro","remainingSeconds":54,"segmentEndDate":0,"segmentIndex":0,"segmentCount":3,"isPaused":false,"accentPaletteRaw":"mint"}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(TaktTimerAttributes.ContentState.self, from: json)
        XCTAssertEqual(state.accentPaletteRaw, "mint")
    }

    func testMeetingLiveActivityStateDefaultsAccent() throws {
        let json = """
        {"title":"Standup","elapsedSeconds":12}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(TaktMeetingAttributes.ContentState.self, from: json)
        XCTAssertEqual(state.title, "Standup")
        XCTAssertEqual(state.elapsedSeconds, 12)
        XCTAssertEqual(state.accentPaletteRaw, "tangerine")
        XCTAssertEqual(
            TaktTimeDisplay.islandMeetingElapsedSeconds(
                startedAt: state.startedAt,
                now: state.startedAt.addingTimeInterval(12)
            ),
            12
        )
    }

    func testAccentChangePushesImmediately() {
        let now = Date()
        XCTAssertTrue(
            TaktWidgetSyncService.shouldPush(
                fingerprint: TaktWidgetSyncService.PushFingerprint(
                    presetName: "Keynote",
                    segmentIndex: 0,
                    segmentCount: 3,
                    segmentTitle: "Intro",
                    remainingSeconds: 90,
                    isPaused: false,
                    runState: .running,
                    accentPaletteRaw: "mint"
                ),
                lastFingerprint: fingerprint(),
                lastPushAt: now.addingTimeInterval(-1),
                now: now
            )
        )
    }
}
