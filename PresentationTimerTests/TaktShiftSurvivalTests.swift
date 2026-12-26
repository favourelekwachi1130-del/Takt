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
        let interval = TaktTimeDisplay.countUpInterval(startedAt: start, now: now)
        XCTAssertEqual(interval.lowerBound, start)
        XCTAssertEqual(interval.upperBound, start.addingTimeInterval(8 * 3600))
        let future = TaktTimeDisplay.countUpInterval(
            startedAt: start.addingTimeInterval(120),
            now: start
        )
        XCTAssertEqual(future.lowerBound, start)
        XCTAssertGreaterThan(future.upperBound, start)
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

    func testInterruptionPausesThenResumesTheSameMeeting() {
        XCTAssertEqual(
            TaktListenInterruptionPolicy.interruptionAction(
                kind: .began,
                source: .iPhoneMicrophone,
                magSafeConnected: false,
                magSafeIsCurrentInput: false,
                hasAudioInput: true
            ),
            .pause(.audioInterrupted)
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.interruptionAction(
                kind: .ended,
                source: .iPhoneMicrophone,
                magSafeConnected: false,
                magSafeIsCurrentInput: false,
                hasAudioInput: true
            ),
            .resume
        )
        XCTAssertEqual(TaktListenHaltReason.audioInterrupted.pausedMessage, "Listening paused for the call.")
        XCTAssertEqual(
            TaktListenHaltReason.audioInterrupted.userMessage.contains("saved"),
            true
        )
    }

    func testAutoResumePolicyPrefersTheSameLiveMeeting() {
        let now = Date(timeIntervalSince1970: 50_000)
        let recent = TaktListenResumePolicy.Inputs(
            listeningWasActive: true,
            unfinishedMeeting: true,
            consentRecorded: true,
            microphoneGranted: true,
            source: .iPhoneMicrophone,
            magSafeConnected: false,
            magSafeIsCurrentInput: false,
            lastScenePhase: .background,
            lastHeartbeatAt: now.addingTimeInterval(-30),
            now: now,
            userStopped: false
        )
        XCTAssertEqual(TaktListenResumePolicy.decision(recent), .autoResume)

        var forceQuitSameSession = recent
        forceQuitSameSession.lastScenePhase = .active
        XCTAssertEqual(TaktListenResumePolicy.decision(forceQuitSameSession), .autoResume)

        var staleForceQuit = recent
        staleForceQuit.lastScenePhase = .active
        staleForceQuit.lastHeartbeatAt = now.addingTimeInterval(-3_600)
        XCTAssertEqual(TaktListenResumePolicy.decision(staleForceQuit), .offerResume)

        var stopped = recent
        stopped.userStopped = true
        XCTAssertEqual(TaktListenResumePolicy.decision(stopped), .none)
    }

    func testMagSafeResumeNeverFallsBackToThePhoneMic() {
        let now = Date(timeIntervalSince1970: 60_000)
        let missing = TaktListenResumePolicy.Inputs(
            listeningWasActive: true,
            unfinishedMeeting: true,
            consentRecorded: true,
            microphoneGranted: true,
            source: .magSafeListener,
            magSafeConnected: false,
            magSafeIsCurrentInput: false,
            lastScenePhase: .background,
            lastHeartbeatAt: now,
            now: now,
            userStopped: false
        )
        XCTAssertEqual(TaktListenResumePolicy.decision(missing), .blockedMagSafe)
        XCTAssertFalse(
            TaktListenResumePolicy.magSafeResumeAllowed(
                source: .magSafeListener,
                magSafeConnected: false,
                magSafeIsCurrentInput: false
            )
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.interruptionAction(
                kind: .ended,
                source: .magSafeListener,
                magSafeConnected: false,
                magSafeIsCurrentInput: false,
                hasAudioInput: true
            ),
            .halt(.magSafeDisconnected)
        )
        XCTAssertTrue(
            TaktListenResumePolicy.blockedMessage(for: .blockedMagSafe)?
                .contains("phone mic is not treated as the hardware") == true
        )
    }

    func testCompleteLiveTranscriptSkipsAFullCAFReread() {
        let start = Date(timeIntervalSince1970: 1_800_400_000)
        let end = start.addingTimeInterval(3_600)
        let lines = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(4), text: "Opening stays.", isFinal: true),
            TaktTranscriptLine(spokenAt: end.addingTimeInterval(-8), text: "Closing stays.", isFinal: true)
        ]
        XCTAssertFalse(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: lines,
                startedAt: start,
                endedAt: end,
                recordingDuration: 3_600,
                lastLiveCaptureAt: end.addingTimeInterval(-2)
            )
        )
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: [],
                startedAt: start,
                endedAt: end,
                recordingDuration: 3_600,
                lastLiveCaptureAt: end
            )
        )
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: [
                    TaktTranscriptLine(spokenAt: start.addingTimeInterval(2_400), text: "Only the tail.", isFinal: true)
                ],
                startedAt: start,
                endedAt: end,
                recordingDuration: 3_600,
                lastLiveCaptureAt: end
            )
        )
    }

    func testEightySecondTrailingLiveWindowMustRereadTheCAF() {
        let start = Date(timeIntervalSince1970: 1_800_410_000)
        let end = start.addingTimeInterval(80)
        let trailingOnly = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(60), text: "Only the last twenty seconds.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(78), text: "The ending stayed.", isFinal: true)
        ]
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: trailingOnly,
                startedAt: start,
                endedAt: end,
                recordingDuration: 80,
                lastLiveCaptureAt: end.addingTimeInterval(-1)
            ),
            "A fresh lastLiveCaptureAt must not hide a missing opening on a short clip."
        )
    }

    func testEightySecondCompleteLiveTranscriptSkipsTheCAFReread() {
        let start = Date(timeIntervalSince1970: 1_800_410_080)
        let end = start.addingTimeInterval(80)
        let covered = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(3), text: "Opening stayed.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(40), text: "The middle stayed.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(77), text: "Closing stayed.", isFinal: true)
        ]
        XCTAssertFalse(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: covered,
                startedAt: start,
                endedAt: end,
                recordingDuration: 80,
                lastLiveCaptureAt: end.addingTimeInterval(-1)
            )
        )
    }

    func testHourPlusCompleteLiveTranscriptSkipsTheCAFReread() {
        let start = Date(timeIntervalSince1970: 1_800_420_000)
        let duration: TimeInterval = 3_900
        let end = start.addingTimeInterval(duration)
        let covered = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(6), text: "Hour opening stayed.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1_800), text: "The middle stayed.", isFinal: true),
            TaktTranscriptLine(spokenAt: end.addingTimeInterval(-10), text: "Hour closing stayed.", isFinal: true)
        ]
        XCTAssertFalse(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: covered,
                startedAt: start,
                endedAt: end,
                recordingDuration: duration,
                lastLiveCaptureAt: end.addingTimeInterval(-2)
            )
        )
    }

    func testEmptyLiveLinesWithARealRecordingMustRereadTheCAF() {
        let start = Date(timeIntervalSince1970: 1_800_430_000)
        let end = start.addingTimeInterval(80)
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: [],
                startedAt: start,
                endedAt: end,
                recordingDuration: 80,
                lastLiveCaptureAt: end
            )
        )
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: [
                    TaktTranscriptLine(spokenAt: start.addingTimeInterval(10), text: "   ", isFinal: true)
                ],
                startedAt: start,
                endedAt: end,
                recordingDuration: 80,
                lastLiveCaptureAt: end
            )
        )
    }

    func testEightySecondLiveTranscriptThatEndsEarlyMustRereadTheCAF() {
        let start = Date(timeIntervalSince1970: 1_800_440_000)
        let end = start.addingTimeInterval(80)
        let endedEarly = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(4), text: "Opening stayed.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(40), text: "Then the live window stopped.", isFinal: true)
        ]
        XCTAssertTrue(
            TaktTranscriptCoverage.needsFileReread(
                liveLines: endedEarly,
                startedAt: start,
                endedAt: end,
                recordingDuration: 80,
                lastLiveCaptureAt: end.addingTimeInterval(-1)
            )
        )
    }

    func testIdleTimerSleepsUnlessTheLiveSurfaceIsVisible() {
        XCTAssertTrue(
            TaktIdleTimerPolicy.shouldKeepScreenAwake(
                sceneIsActive: true,
                lookingAtLiveTalk: true,
                lookingAtLiveMeeting: false
            )
        )
        XCTAssertTrue(
            TaktIdleTimerPolicy.shouldKeepScreenAwake(
                sceneIsActive: true,
                lookingAtLiveTalk: false,
                lookingAtLiveMeeting: true
            )
        )
        XCTAssertFalse(
            TaktIdleTimerPolicy.shouldKeepScreenAwake(
                sceneIsActive: true,
                lookingAtLiveTalk: false,
                lookingAtLiveMeeting: false
            )
        )
        XCTAssertFalse(
            TaktIdleTimerPolicy.shouldKeepScreenAwake(
                sceneIsActive: false,
                lookingAtLiveTalk: true,
                lookingAtLiveMeeting: true
            )
        )
        XCTAssertEqual(TaktBackgroundWorkPolicy.clockInterval(sceneIsActive: false), 15)
        XCTAssertFalse(TaktBackgroundWorkPolicy.shouldPublishUIClock(sceneIsActive: false))
        XCTAssertGreaterThan(
            TaktBackgroundWorkPolicy.diarizationInterval(sceneIsActive: false),
            TaktBackgroundWorkPolicy.diarizationInterval(sceneIsActive: true)
        )
    }

    func testListedButNotCurrentMagSafeIsNotTreatedAsTheActiveMic() {
        XCTAssertFalse(
            TaktMagSafeListener.captureAllowed(connected: true, isCurrentInput: false)
        )
        XCTAssertTrue(
            TaktMagSafeListener.captureAllowed(connected: true, isCurrentInput: true)
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.routeChangeAction(
                source: .magSafeListener,
                magSafeConnected: true,
                magSafeIsCurrentInput: false,
                hasAudioInput: true
            ),
            .halt(.magSafeDisconnected)
        )
        XCTAssertEqual(
            TaktListenInterruptionPolicy.interruptionAction(
                kind: .ended,
                source: .magSafeListener,
                magSafeConnected: true,
                magSafeIsCurrentInput: false,
                hasAudioInput: true
            ),
            .halt(.magSafeDisconnected)
        )
        XCTAssertEqual(
            TaktListenResumePolicy.decision(
                TaktListenResumePolicy.Inputs(
                    listeningWasActive: true,
                    unfinishedMeeting: true,
                    consentRecorded: true,
                    microphoneGranted: true,
                    source: .magSafeListener,
                    magSafeConnected: true,
                    magSafeIsCurrentInput: false,
                    lastScenePhase: .background,
                    lastHeartbeatAt: Date(timeIntervalSince1970: 70_000),
                    now: Date(timeIntervalSince1970: 70_000),
                    userStopped: false
                )
            ),
            .blockedMagSafe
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

        let meetingsURL = directory.appendingPathComponent("meetings.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: meetingsURL.path))
        XCTAssertFalse((try? Data(contentsOf: meetingsURL))?.isEmpty ?? true)
        #if os(iOS)
        if let protection = try? FileManager.default.attributesOfItem(atPath: meetingsURL.path)[.protectionKey] as? FileProtectionType {
            XCTAssertNotEqual(protection, .none)
            XCTAssertTrue(
                protection == .complete
                    || protection == .completeUntilFirstUserAuthentication
                    || protection == .completeUnlessOpen
            )
        }
        #endif
    }

    func testProtectedMeetingMetadataRemainsReadableForResume() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let started = Date(timeIntervalSince1970: 1_800_100_050)
        store.upsert(
            TaktMeetingRecord(
                id: UUID(),
                title: "Protected standup",
                startedAt: started,
                endedAt: nil,
                source: .iPhoneMicrophone,
                lines: [
                    TaktTranscriptLine(spokenAt: started, text: "Keep this line.", isFinal: true)
                ],
                interpretation: nil,
                consentGrantedAt: started,
                audioFileName: "protected.caf",
                speakerSense: .pause,
                listeningWasActive: true
            )
        )
        try Data("caf".utf8).write(to: store.audioFileURL(named: "protected.caf"))
        store.protectRecordingAudio(named: "protected.caf")

        let listenStore = TaktLiveListenStore(directory: directory)
        listenStore.save(
            TaktLiveListenSnapshot(
                meetingID: store.unfinishedMeetings[0].id,
                listeningActive: true,
                userStopped: false,
                source: .iPhoneMicrophone,
                lastHeartbeatAt: started,
                lastScenePhase: .background,
                interruptionPaused: false
            )
        )

        let reloaded = TaktMeetingStore(directory: directory)
        XCTAssertEqual(reloaded.unfinishedMeetings.first?.lines.first?.text, "Keep this line.")
        XCTAssertEqual(TaktLiveListenStore(directory: directory).load()?.listeningActive, true)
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

    func testPauseThenResumeKeepsTheSameMeetingAndOpeningLine() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let transcriber = ShiftScriptedTranscriber(chunks: [
            TaktTranscriptChunk(text: "Opening stays on resume.", isFinal: true)
        ])
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            liveListenStore: TaktLiveListenStore(directory: directory),
            microphoneGranted: { true },
            now: { Date(timeIntervalSince1970: 1_800_100_200) }
        )
        assistant.startListening(title: "Call during standup", source: .iPhoneMicrophone, consentGranted: true)
        try? await Task.sleep(for: .milliseconds(50))
        let meetingID = assistant.activeMeeting?.id
        await assistant.pauseForInterruption(reason: .phoneCall)
        XCTAssertTrue(assistant.isPausedForInterruption)
        XCTAssertEqual(assistant.listenStatus, "Listening paused for the call.")
        XCTAssertEqual(store.unfinishedMeetings.first?.id, meetingID)
        await assistant.resumeAfterInterruptionIfPossible()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(assistant.isListening)
        XCTAssertEqual(assistant.activeMeeting?.id, meetingID)
        XCTAssertEqual(assistant.liveLines.first?.text, "Opening stays on resume.")
        XCTAssertEqual(assistant.listenStatus, "Listening again.")
    }

    func testLaunchAutoResumeKeepsTheUnfinishedMeeting() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let started = Date(timeIntervalSince1970: 1_800_100_300)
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
            speakerSense: .pause,
            lastLiveCaptureAt: started,
            listeningWasActive: true
        )
        store.upsert(meeting)
        try? Data("caf".utf8).write(to: store.audioFileURL(named: "shift.caf"))
        let listenStore = TaktLiveListenStore(directory: directory)
        listenStore.save(
            TaktLiveListenSnapshot(
                meetingID: meeting.id,
                listeningActive: true,
                userStopped: false,
                source: .iPhoneMicrophone,
                lastHeartbeatAt: started,
                lastScenePhase: .background,
                interruptionPaused: false
            )
        )
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ShiftScriptedTranscriber(chunks: [
                TaktTranscriptChunk(text: "And then we continued.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer(),
            liveListenStore: listenStore,
            microphoneGranted: { true },
            now: { started.addingTimeInterval(40) }
        )
        await assistant.restoreAfterLaunch()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(assistant.isListening)
        XCTAssertEqual(assistant.activeMeeting?.id, meeting.id)
        XCTAssertEqual(assistant.liveLines.first?.text, "We opened with the tape.")
    }

    func testStopRereadsTheRecordingAndKeepsACompleteLiveTranscript() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let transcriber = ShiftCountingTranscriber(chunks: [
            TaktTranscriptChunk(text: "Opening stays.", isFinal: true),
            TaktTranscriptChunk(text: "Closing stays.", isFinal: true)
        ])
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_500_000) }
        )
        assistant.startListening(title: "Hour meeting", source: .iPhoneMicrophone, consentGranted: true)
        try? await Task.sleep(for: .milliseconds(50))
        assistant.persistLiveCapture()
        let finished = await assistant.stopAndInterpret()
        XCTAssertGreaterThan(transcriber.recordingReadCount, 0)
        XCTAssertEqual(finished?.lines.first?.text, "Opening stays.")
        XCTAssertEqual(finished?.lines.last?.text, "Closing stays.")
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

        let later = ShiftManualClock(sampled.addingTimeInterval(25))
        let continued = TimerEngine(nowProvider: { later.now })
        continued.restore(
            preset: snapshot!.preset,
            runState: snapshot!.runState,
            segmentIndex: snapshot!.segmentIndex,
            elapsedInSegment: snapshot!.elapsedInSegment,
            sessionStartedAt: snapshot!.sessionStartedAt,
            sessionEndedAt: snapshot!.sessionEndedAt,
            completedSegmentActualElapsed: snapshot!.completedSegmentActualElapsed,
            sampledAt: snapshot!.sampledAt
        )
        XCTAssertEqual(continued.runState, .running)
        XCTAssertEqual(continued.currentSegmentIndex, 1)
        XCTAssertEqual(continued.elapsedInCurrentSegment, 5, accuracy: 0.05)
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
            TaktTestMeetingAudio.writeSilentCAF(to: recordingURL)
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

private final class ShiftCountingTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]
    private(set) var recordingReadCount = 0
    private var continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation?

    init(chunks: [TaktTranscriptChunk]) {
        self.chunks = chunks
    }

    func transcriptStream(preferMagSafeListener: Bool, recordingURL: URL?) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        if let recordingURL {
            TaktTestMeetingAudio.writeSilentCAF(to: recordingURL)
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
        recordingReadCount += 1
        return chunks.map(\.text).joined(separator: " ")
    }

    func transcribeRecordingLines(at url: URL) async throws -> [TaktTranscriptChunk] {
        recordingReadCount += 1
        return chunks
    }
}

private final class ShiftManualClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
