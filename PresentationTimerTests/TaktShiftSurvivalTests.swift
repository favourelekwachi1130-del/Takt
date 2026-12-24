import XCTest
@testable import PresentationTimer

/// Shift survival: recovery, bounded sample RAM, honest interruptions, and Island clocks.
@MainActor
final class TaktShiftSurvivalTests: XCTestCase {
    func testSampleStoreKeepsOnlyALiveWindowAndRemembersDroppedTime() {
        let store = TaktMeetingSampleStore(liveWindowSeconds: 1)
        store.start()
        let rate = Int(TaktAudioResampler.whisperSampleRate)
        store.append(Array(repeating: Float(0.1), count: rate))
        store.append(Array(repeating: Float(0.2), count: rate))
        store.append(Array(repeating: Float(0.3), count: rate / 2))

        XCTAssertEqual(store.sampleCount, rate)
        XCTAssertEqual(store.capturedSampleCount, rate * 2 + rate / 2)
        XCTAssertEqual(store.capturedDuration, 2.5, accuracy: 0.001)

        let suffix = store.snapshotSuffix(seconds: 0.5)
        XCTAssertEqual(suffix.samples.count, rate / 2)
        XCTAssertEqual(suffix.startOffset, 2.0, accuracy: 0.001)
        XCTAssertEqual(suffix.samples.first, 0.3)
        store.stop()
        XCTAssertEqual(store.sampleCount, 0)
        XCTAssertEqual(store.capturedSampleCount, 0)
    }

    func testLiveSampleWindowDropsConsumedAudioWithoutLosingTheCursor() {
        var samples = Array(repeating: Float(1), count: 100)
        var cursor = 40
        TaktLiveSampleWindow.trim(samples: &samples, cursor: &cursor, keepOverlap: 10, maxSamples: 80)
        XCTAssertEqual(samples.count, 70)
        XCTAssertEqual(cursor, 10)

        samples = Array(repeating: Float(1), count: 200)
        cursor = 20
        TaktLiveSampleWindow.trim(samples: &samples, cursor: &cursor, keepOverlap: 5, maxSamples: 50)
        XCTAssertEqual(samples.count, 50)
        XCTAssertGreaterThanOrEqual(cursor, 0)
        XCTAssertLessThanOrEqual(cursor, samples.count)
    }

    func testIslandTalkClockFollowsTheEndDateWhenPushesStop() {
        let now = Date(timeIntervalSince1970: 10_000)
        let end = now.addingTimeInterval(42)
        XCTAssertEqual(
            TaktTimeDisplay.islandTalkRemainingSeconds(
                isPaused: false,
                remainingSeconds: 90,
                segmentEndDate: end,
                now: now
            ),
            42
        )
        XCTAssertEqual(
            TaktTimeDisplay.islandTalkRemainingSeconds(
                isPaused: true,
                remainingSeconds: 17,
                segmentEndDate: end,
                now: now
            ),
            17
        )
        XCTAssertEqual(
            TaktTimeDisplay.islandTalkRemainingSeconds(
                isPaused: false,
                remainingSeconds: 12,
                segmentEndDate: now.addingTimeInterval(-1),
                now: now
            ),
            0
        )
    }

    func testIslandMeetingClockCountsFromTheRecordedStart() {
        let start = Date(timeIntervalSince1970: 20_000)
        let now = start.addingTimeInterval(3_661)
        XCTAssertEqual(TaktTimeDisplay.islandMeetingElapsedSeconds(startedAt: start, now: now), 3_661)
        let interval = TaktTimeDisplay.countUpInterval(startedAt: start)
        XCTAssertEqual(interval.lowerBound, start)
        XCTAssertEqual(interval.upperBound, start.addingTimeInterval(8 * 3600))
    }

    func testMeetingLiveActivityStateKeepsStartedAt() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let original = TaktMeetingAttributes.ContentState(
            title: "Standup",
            elapsedSeconds: 12,
            startedAt: start
        )
        let data = try JSONEncoder().encode(original)
        let state = try JSONDecoder().decode(TaktMeetingAttributes.ContentState.self, from: data)
        XCTAssertEqual(state.startedAt, start)
        XCTAssertEqual(state.elapsedSeconds, 12)
    }

    func testInterruptionAlwaysHaltsInsteadOfPretendingToListen() {
        XCTAssertEqual(
            TaktListenInterruptionPolicy.haltReason(
                kind: .began,
                source: .iPhoneMicrophone,
                magSafeConnected: false,
                hasAudioInput: true
            ),
            .audioInterrupted
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.haltReason(
                kind: .ended,
                source: .iPhoneMicrophone,
                magSafeConnected: false,
                hasAudioInput: true
            ),
            .audioInterrupted
        )
        XCTAssertEqual(
            TaktListenHaltReason.audioInterrupted.userMessage.contains("saved"),
            true
        )
    }

    func testMagSafeDisconnectNeverFallsBackToThePhoneMic() {
        XCTAssertEqual(
            TaktListenInterruptionPolicy.magSafeRouteHalt(source: .magSafeListener, magSafeConnected: false),
            .magSafeDisconnected
        )
        XCTAssertNil(
            TaktListenInterruptionPolicy.magSafeRouteHalt(source: .iPhoneMicrophone, magSafeConnected: false)
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.routeChangeHalt(
                source: .magSafeListener,
                magSafeConnected: false,
                hasAudioInput: true
            ),
            .magSafeDisconnected
        )
        XCTAssertTrue(
            TaktListenHaltReason.magSafeDisconnected.userMessage.contains("phone mic is not treated as the hardware")
        )
    }

    func testUnfinishedMeetingKeepsTranscriptAndAudioNameAcrossReload() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let started = Date(timeIntervalSince1970: 1_800_100_000)
        let meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Shift standup",
            startedAt: started,
            endedAt: nil,
            source: .iPhoneMicrophone,
            lines: [
                TaktTranscriptLine(spokenAt: started, text: "We opened with the tape.", isFinal: true)
            ],
            interpretation: nil,
            consentGrantedAt: started,
            audioFileName: "shift.caf",
            speakerSense: .pause
        )
        store.upsert(meeting)
        try? Data("caf".utf8).write(to: store.audioFileURL(named: "shift.caf"))

        let reloaded = TaktMeetingStore(directory: directory)
        XCTAssertEqual(reloaded.unfinishedMeetings.count, 1)
        XCTAssertEqual(reloaded.unfinishedMeetings.first?.lines.first?.text, "We opened with the tape.")
        XCTAssertNotNil(reloaded.audioURL(for: reloaded.unfinishedMeetings[0]))
    }

    func testHaltLeavesTheMeetingUnfinishedWithTheCapturedLines() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ShiftScriptedTranscriber(chunks: [
                TaktTranscriptChunk(text: "Keep the opening line.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_100_100) }
        )
        assistant.startListening(title: "Long meeting", source: .iPhoneMicrophone, consentGranted: true)
        try? await Task.sleep(for: .milliseconds(50))
        assistant.persistLiveCapture()
        await assistant.haltListening(reason: .audioInterrupted)

        XCTAssertFalse(assistant.isListening)
        XCTAssertEqual(store.unfinishedMeetings.count, 1)
        XCTAssertEqual(store.unfinishedMeetings.first?.lines.first?.text, "Keep the opening line.")
        XCTAssertEqual(assistant.lastError, TaktListenHaltReason.audioInterrupted.userMessage)
        XCTAssertNil(store.meetings.first?.endedAt)
    }

    func testSeveralMeetingsStayInTheListAfterADay() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        for index in 1...3 {
            let assistant = TaktMeetingAssistant(
                store: store,
                transcriber: ShiftScriptedTranscriber(
                    chunks: [TaktTranscriptChunk(text: "Meeting \(index) decided to ship.", isFinal: true)],
                    recordingTranscript: "Meeting \(index) decided to ship."
                ),
                diarizer: TaktNoOpMeetingDiarizer(),
                now: { Date(timeIntervalSince1970: 1_800_200_000 + Double(index) * 60) }
            )
            assistant.startListening(title: "Meeting \(index)", source: .iPhoneMicrophone, consentGranted: true)
            try? await Task.sleep(for: .milliseconds(40))
            _ = await assistant.stopAndInterpret()
        }

        XCTAssertEqual(store.meetings.filter { !$0.isUnfinished }.count, 3)
        XCTAssertEqual(Set(store.meetings.map(\.title)), Set(["Meeting 1", "Meeting 2", "Meeting 3"]))
        XCTAssertTrue(store.meetings.allSatisfy { $0.interpretation != nil })
    }

    func testLiveTalkSnapshotSurvivesReloadAndCatchesTheClockUp() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let talkStore = TaktLiveTalkStore(directory: directory)
        let preset = Preset(
            name: "Keynote",
            segments: [
                Segment(title: "Open", durationSeconds: 30),
                Segment(title: "Close", durationSeconds: 30)
            ]
        )
        let sampled = Date(timeIntervalSince1970: 5_000)
        talkStore.saveLive(
            TaktLiveTalkSnapshot(
                preset: preset,
                runStateRaw: "running",
                segmentIndex: 0,
                elapsedInSegment: 10,
                sampledAt: sampled,
                sessionStartedAt: sampled.addingTimeInterval(-10),
                sessionEndedAt: nil,
                completedSegmentActualElapsed: []
            )
        )

        let reloaded = TaktLiveTalkStore(directory: directory)
        let snapshot = reloaded.loadLive()
        XCTAssertEqual(snapshot?.preset.name, "Keynote")
        XCTAssertEqual(snapshot?.runState, .running)

        let clock = ShiftManualClock(sampled.addingTimeInterval(8))
        let engine = TimerEngine(nowProvider: { clock.now })
        engine.restore(
            preset: snapshot!.preset,
            runState: snapshot!.runState,
            segmentIndex: snapshot!.segmentIndex,
            elapsedInSegment: snapshot!.elapsedInSegment,
            sessionStartedAt: snapshot!.sessionStartedAt,
            sessionEndedAt: snapshot!.sessionEndedAt,
            completedSegmentActualElapsed: snapshot!.completedSegmentActualElapsed,
            sampledAt: snapshot!.sampledAt
        )
        XCTAssertEqual(engine.runState, .running)
        XCTAssertEqual(engine.elapsedInCurrentSegment, 18, accuracy: 0.05)
        XCTAssertEqual(engine.remainingInSegment, 12, accuracy: 0.05)
    }

    func testTalkRecapsStayAfterSeveralFinishedTalks() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktLiveTalkStore(directory: directory)
        for index in 1...3 {
            store.recordRecap(
                TaktTalkRecapRecord(
                    id: UUID(),
                    presetName: "Talk \(index)",
                    finishedAt: Date(timeIntervalSince1970: Double(index)),
                    wallSeconds: 60,
                    plannedSeconds: 60,
                    segmentCount: 2
                )
            )
        }
        let reloaded = TaktLiveTalkStore(directory: directory)
        XCTAssertEqual(reloaded.recaps.map(\.presetName), ["Talk 3", "Talk 2", "Talk 1"])
    }

    func testRecoveredInterpretationKeepsTheOpeningLine() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let started = Date(timeIntervalSince1970: 1_800_300_000)
        let meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Recovered",
            startedAt: started,
            endedAt: nil,
            source: .iPhoneMicrophone,
            lines: [
                TaktTranscriptLine(spokenAt: started, text: "Opening stays.", isFinal: true),
                TaktTranscriptLine(spokenAt: started.addingTimeInterval(20), text: "Later line.", isFinal: true)
            ],
            interpretation: nil,
            consentGrantedAt: started,
            audioFileName: nil,
            speakerSense: .pause
        )
        store.upsert(meeting)
        let recovered = await TaktMeetingAssistant(
            store: store,
            diarizer: TaktNoOpMeetingDiarizer()
        ).interpretRecovered(meeting)
        XCTAssertEqual(recovered.lines.first?.text, "Opening stays.")
        XCTAssertNotNil(recovered.endedAt)
        XCTAssertTrue(store.unfinishedMeetings.isEmpty)
    }
}

private final class ShiftScriptedTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]
    let recordingTranscript: String
    private var continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation?

    init(chunks: [TaktTranscriptChunk], recordingTranscript: String = "") {
        self.chunks = chunks
        self.recordingTranscript = recordingTranscript
    }

    func transcriptStream(preferMagSafeListener: Bool, recordingURL: URL?) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        if let recordingURL {
            try? Data("caf".utf8).write(to: recordingURL)
        }
        return AsyncThrowingStream { continuation in
            self.continuation = continuation
            for chunk in chunks {
                continuation.yield(chunk)
            }
        }
    }

    func requestStop() {
        continuation?.finish()
        continuation = nil
    }

    func transcribeRecording(at url: URL) async throws -> String {
        recordingTranscript
    }
}

private final class ShiftManualClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
