import AVFoundation
import XCTest
@testable import PresentationTimer

enum TaktTestMeetingAudio {
    /// Writes a silent CAF the meeting loader can measure. Dummy bytes have no duration,
    /// so Stop would skip the recording re-read.
    static func writeSilentCAF(to url: URL, seconds: TimeInterval = 2) {
        let sampleRate = 16_000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let frames = AVAudioFrameCount(max(1, seconds * sampleRate))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return }
            buffer.frameLength = frames
            try file.write(from: buffer)
        } catch {
            try? Data("caf".utf8).write(to: url)
        }
    }
}

@MainActor
final class TaktMeetingMindTests: XCTestCase {

    func testInterpreterCopiesDecisionsAndActionsFromTranscript() {
        let meeting = meeting(
            title: "Launch review",
            lines: [
                "The room is ready.",
                "We decided to ship the MagSafe listener in March.",
                "I will follow up with legal by Friday.",
                "Who will own the packaging?"
            ]
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(interpretation.decisions.map(\.text), ["We decided to ship the MagSafe listener in March."])
        XCTAssertEqual(interpretation.actions.map(\.text), ["I will follow up with legal by Friday."])
        XCTAssertEqual(interpretation.openQuestions.map(\.text), ["Who will own the packaging?"])
        XCTAssertTrue(interpretation.summary.contains("We decided to ship the MagSafe listener in March."))
        XCTAssertTrue(interpretation.summary.contains("1:30"))
        XCTAssertTrue(interpretation.summary.contains("Open question: Who will own the packaging?"))
        XCTAssertTrue(interpretation.summary.contains("What happened:"))
        XCTAssertTrue(interpretation.summary.contains("What was decided:"))
        XCTAssertTrue(interpretation.summary.contains("What is still open:"))
        XCTAssertTrue(interpretation.summary.contains("Speaker 1 said \"We decided to ship the MagSafe listener in March.\""))
        XCTAssertTrue(interpretation.summary.contains("Speaker 1 asked \"Who will own the packaging?\""))
        XCTAssertTrue(interpretation.decisions.allSatisfy { $0.sourceLabel.hasPrefix("Said by Speaker") })
        XCTAssertEqual(interpretation.generatedAt, meeting.endedAt)
    }

    func testExplanatoryInterpretationStaysRootedInCapturedLines() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Blade Runner",
            startedAt: start,
            endedAt: start.addingTimeInterval(80),
            source: .iPhoneMicrophone,
            lines: [
                "I've seen things you people wouldn't believe.",
                "Attack ships on fire off the shoulder of Orion.",
                "All those moments will be lost in time, like tears in rain.",
                "Time to die."
            ].enumerated().map { index, text in
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(TimeInterval((index + 1) * 15)),
                    text: text,
                    isFinal: true,
                    speakerIndex: 1,
                    turnIndex: index
                )
            },
            interpretation: nil
        )
        meeting.lines = TaktMeetingChat.rename(speakerIndex: 1, to: "Riley", in: meeting.lines)

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertTrue(interpretation.decisions.isEmpty)
        XCTAssertTrue(interpretation.actions.isEmpty)
        XCTAssertTrue(interpretation.openQuestions.isEmpty)
        XCTAssertTrue(interpretation.summary.contains("No explicit decision, action, or question was captured."))
        XCTAssertTrue(interpretation.summary.contains("Riley opened with \"I've seen things you people wouldn't believe.\""))
        XCTAssertTrue(interpretation.summary.contains("The captured thread turns at Riley: \"All those moments will be lost in time, like tears in rain.\""))
        XCTAssertTrue(interpretation.summary.contains("Riley closed with \"Time to die.\""))
        XCTAssertTrue(interpretation.summary.contains("I've seen things you people wouldn't believe."))
        XCTAssertTrue(interpretation.summary.contains("Attack ships on fire off the shoulder of Orion."))
        XCTAssertTrue(interpretation.summary.contains("All those moments will be lost in time, like tears in rain."))
        XCTAssertTrue(interpretation.summary.contains("Time to die."))
        XCTAssertFalse(interpretation.summary.localizedCaseInsensitiveContains("Deckard"))
        XCTAssertFalse(interpretation.summary.localizedCaseInsensitiveContains("replicant"))
        XCTAssertFalse(interpretation.summary.localizedCaseInsensitiveContains("Roy Batty"))
        XCTAssertFalse(interpretation.summary.contains("They decided"))
        for line in meeting.lines {
            XCTAssertTrue(interpretation.summary.contains(line.text))
        }
    }

    func testInterpreterDoesNotInventNotesWhenNothingWasSaid() {
        let meeting = meeting(title: "Empty", lines: [])
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(interpretation.summary, "No finished speech was captured, so there is nothing to interpret.")
        XCTAssertTrue(interpretation.decisions.isEmpty)
        XCTAssertTrue(interpretation.actions.isEmpty)
        XCTAssertTrue(interpretation.remembered.isEmpty)
    }

    func testInterpreterRemembersPriorCardsThatMatchThisMeeting() {
        let prior = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "We decided to ship the MagSafe listener in March.",
            meetingID: UUID(),
            learnedAt: Date(timeIntervalSince1970: 1_700_000_000),
            hitCount: 1
        )
        let meeting = meeting(
            title: "Launch review",
            lines: ["Checking the MagSafe listener ship date from last time."]
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [prior])

        XCTAssertEqual(interpretation.remembered.map(\.text), [prior.note])
        XCTAssertEqual(interpretation.remembered.first?.sourceID, prior.id.uuidString)
        XCTAssertTrue(interpretation.summary.contains(prior.note))
    }

    func testLearnerReinforcesTheSameDecisionInsteadOfDuplicatingIt() {
        let first = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "We decided to ship in March.",
            meetingID: UUID(),
            learnedAt: Date(timeIntervalSince1970: 10),
            hitCount: 1
        )
        let again = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "We decided to ship in March.",
            meetingID: UUID(),
            learnedAt: Date(timeIntervalSince1970: 20),
            hitCount: 1
        )

        let merged = TaktKnowledgeLearner.merge(existing: [first], learned: [again])

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].hitCount, 2)
        XCTAssertEqual(merged[0].learnedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(merged[0].id, first.id)
    }

    func testMagSafeNameCheckRequiresTaktAndAListenerToken() {
        XCTAssertTrue(TaktMagSafeListener.isListenerName("Takt MagSafe Listener"))
        XCTAssertTrue(TaktMagSafeListener.isListenerName("Takt Listen"))
        XCTAssertFalse(TaktMagSafeListener.isListenerName("iPhone Microphone"))
        XCTAssertFalse(TaktMagSafeListener.isListenerName("AirPods Pro"))
        XCTAssertFalse(TaktMagSafeListener.isListenerName("MagSafe Charger"))
    }

    func testCheckListenerReportsMissingHardwareInsteadOfLookingIdle() {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: []),
            diarizer: TaktNoOpMeetingDiarizer()
        )

        XCTAssertNil(assistant.listenerCheckMessage)
        assistant.checkListener()

        XCTAssertEqual(assistant.hardware.connected, false)
        XCTAssertEqual(
            assistant.listenerCheckMessage,
            TaktMagSafeListener.checkMessage(for: assistant.hardware)
        )
        XCTAssertTrue(assistant.listenerCheckMessage?.contains("not connected") == true)
        XCTAssertFalse(assistant.isListening)
    }

    func testStorePersistsMeetingsAndKnowledgeOnDevice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        var recorded = meeting(title: "Launch review", lines: ["We decided to ship in March."])
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: recorded, knowledge: [])
        recorded.interpretation = interpretation

        store.upsert(recorded)
        store.learn(from: recorded, interpretation: interpretation)

        let reloaded = TaktMeetingStore(directory: directory)
        XCTAssertEqual(reloaded.meetings.map(\.title), ["Launch review"])
        XCTAssertEqual(reloaded.knowledge.map(\.note), ["We decided to ship in March."])
    }

    func testAssistantRefusesToListenWithoutConsent() {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: []),
            diarizer: TaktNoOpMeetingDiarizer()
        )

        assistant.startListening(title: "Standup", source: .iPhoneMicrophone, consentGranted: false)

        XCTAssertFalse(assistant.isListening)
        XCTAssertNil(assistant.activeMeeting)
        XCTAssertEqual(
            assistant.lastError,
            "Listening starts only after everyone in the room has been told and you confirm consent."
        )
    }

    func testAssistantRefusesMagSafeWhenTheAccessoryIsMissing() {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: []),
            diarizer: TaktNoOpMeetingDiarizer()
        )

        assistant.startListening(title: "Standup", source: .magSafeListener, consentGranted: true)

        XCTAssertFalse(assistant.isListening)
        XCTAssertEqual(
            assistant.lastError,
            "The MagSafe listener is not connected. Attach it, or listen with the iPhone microphone."
        )
    }

    func testListedButNotCurrentMagSafeRouteHaltsInsteadOfUsingThePhoneMic() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let hardware = MagSafeHardwareProbe(connected: true, currentInput: true)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: [
                TaktTranscriptChunk(text: "Keep the MagSafe opening.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer(),
            magSafeStatus: { hardware.status },
            magSafeCurrentInput: { hardware.currentInput },
            magSafePreferInput: { hardware.preferCount += 1 }
        )

        assistant.startListening(title: "MagSafe standup", source: .magSafeListener, consentGranted: true)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(assistant.isListening)

        hardware.currentInput = false
        assistant.applyRouteChange(hasAudioInput: true)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertFalse(assistant.isListening)
        XCTAssertEqual(assistant.lastError, TaktListenHaltReason.magSafeDisconnected.userMessage)
        XCTAssertEqual(store.unfinishedMeetings.first?.lines.first?.text, "Keep the MagSafe opening.")
        XCTAssertGreaterThan(hardware.preferCount, 0)
    }

    func testAssistantLearnsFromAFinishedIPhoneRecording() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = ScriptedMeetingTranscriber(chunks: [
            TaktTranscriptChunk(text: "We decided to keep notes on device.", isFinal: true),
            TaktTranscriptChunk(text: "I will send the recap tomorrow.", isFinal: true)
        ])
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )

        assistant.startListening(title: "Privacy review", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 2 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = await assistant.stopAndInterpret()

        XCTAssertEqual(finished?.lines.map(\.text), [
            "We decided to keep notes on device.",
            "I will send the recap tomorrow."
        ])
        XCTAssertEqual(finished?.interpretation?.decisions.first?.text, "We decided to keep notes on device.")
        XCTAssertEqual(finished?.lines.map { TaktSpeakerTurns.displayName(for: $0) }.allSatisfy { $0.hasPrefix("Speaker ") }, true)
        XCTAssertTrue(finished?.lines.allSatisfy { $0.speakerLabel == nil } == true)
        XCTAssertEqual(finished?.speakerSense, .pause)
        XCTAssertEqual(store.knowledge.map(\.note).sorted(), [
            "I will send the recap tomorrow.",
            "We decided to keep notes on device."
        ])
        XCTAssertFalse(assistant.isListening)
        XCTAssertTrue(transcriber.didRequestStop)
        XCTAssertFalse(transcriber.preferMagSafeListener)
        XCTAssertNotNil(transcriber.recordedURL)
        XCTAssertNotNil(finished?.consentGrantedAt)
        XCTAssertNotNil(finished?.audioFileName)
        let reloaded = TaktMeetingStore(directory: store.directory)
        XCTAssertEqual(reloaded.meetings.first?.title, "Privacy review")
    }

    func testAssistantKeepsTheWholeEightySecondSessionInsteadOfTheLastWindow() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = ScriptedMeetingTranscriber(
            chunks: [
                TaktTranscriptChunk(text: "I've seen things you people wouldn't believe.", isFinal: true),
                TaktTranscriptChunk(text: "Attack ships on fire off the shoulder of Orion.", isFinal: true),
                TaktTranscriptChunk(text: "We decided to keep every line of this recording.", isFinal: true),
                TaktTranscriptChunk(text: "All those moments will be lost in time, like tears in rain.", isFinal: true),
                TaktTranscriptChunk(text: "Time to die.", isFinal: false)
            ],
            recordingTranscript: "I've seen things you people wouldn't believe. Attack ships on fire off the shoulder of Orion. We decided to keep every line of this recording. All those moments will be lost in time, like tears in rain. Time to die."
        )
        let start = Date(timeIntervalSince1970: 1_800_000_400)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { start }
        )

        assistant.startListening(title: "Eighty second clip", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 4 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = await assistant.stopAndInterpret()

        XCTAssertNotNil(finished)
        XCTAssertTrue(finished?.transcriptText.contains("I've seen things you people wouldn't believe.") == true)
        XCTAssertTrue(finished?.transcriptText.contains("Attack ships on fire off the shoulder of Orion.") == true)
        XCTAssertTrue(finished?.transcriptText.contains("We decided to keep every line of this recording.") == true)
        XCTAssertTrue(finished?.transcriptText.contains("Time to die.") == true)
        XCTAssertEqual(
            finished?.interpretation?.decisions.first?.text,
            "We decided to keep every line of this recording."
        )
        XCTAssertTrue(transcriber.didRequestStop)
        XCTAssertTrue(transcriber.didTranscribeRecording)
    }

    func testStopAndInterpretPrefersTheFullRecordingWhenLiveOnlyKeptTheTail() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = ScriptedMeetingTranscriber(
            chunks: [
                TaktTranscriptChunk(text: "Time to die.", isFinal: true)
            ],
            recordingTranscript: "I've seen things you people wouldn't believe. We decided to keep the opening. Time to die."
        )
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_500) }
        )

        assistant.startListening(title: "Tail only", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.isEmpty {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = await assistant.stopAndInterpret()

        XCTAssertTrue(finished?.transcriptText.contains("I've seen things you people wouldn't believe.") == true)
        XCTAssertTrue(finished?.transcriptText.contains("We decided to keep the opening.") == true)
        XCTAssertTrue(finished?.transcriptText.contains("Time to die.") == true)
        XCTAssertEqual(finished?.interpretation?.decisions.first?.text, "We decided to keep the opening.")
    }

    func testLiveSpeakerRenameAppliesAcrossTurnsAndStaysOnDevice() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: [
                TaktTranscriptChunk(text: "Kickoff is Monday.", isFinal: true),
                TaktTranscriptChunk(text: "Wait.", isFinal: true),
                TaktTranscriptChunk(text: "Monday works.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_800) }
        )
        assistant.startListening(title: "Rename live", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 3 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(assistant.liveLines.count, 3)
        let firstSpeaker = assistant.liveLines[0].speakerIndex ?? 1
        assistant.renameLiveSpeaker(speakerIndex: firstSpeaker, to: "Riley")

        XCTAssertEqual(
            assistant.liveLines.filter { $0.speakerIndex == firstSpeaker }.map(\.speakerLabel),
            Array(repeating: "Riley", count: assistant.liveLines.filter { $0.speakerIndex == firstSpeaker }.count)
        )
        XCTAssertEqual(store.meetings.first?.lines.filter { $0.speakerIndex == firstSpeaker }.allSatisfy { $0.speakerLabel == "Riley" }, true)
        XCTAssertEqual(assistant.liveLines.map(\.text), ["Kickoff is Monday.", "Wait.", "Monday works."])
        let finished = await assistant.stopAndInterpret()
        XCTAssertEqual(
            finished?.lines.filter { $0.speakerIndex == firstSpeaker }.allSatisfy { $0.speakerLabel == "Riley" },
            true
        )
        XCTAssertTrue(finished?.interpretation?.summary.contains("Riley") == true)
    }

    func testAssistantKeepsInterjectionsAndAnonymousLabels() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = ScriptedMeetingTranscriber(chunks: [
            TaktTranscriptChunk(text: "We decided to keep notes on device.", isFinal: true),
            TaktTranscriptChunk(text: "Wait.", isFinal: true),
            TaktTranscriptChunk(text: "Hold on", isFinal: true),
            TaktTranscriptChunk(text: "Yes", isFinal: true)
        ])
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: ScriptedMeetingDiarizer(segments: [
                TaktTimedSpeaker(clusterID: "Alex", start: 0, end: 30)
            ]),
            now: { Date(timeIntervalSince1970: 1_800_000_300) }
        )

        assistant.startListening(title: "Interjections", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 4 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = await assistant.stopAndInterpret()

        XCTAssertNotNil(finished)
        XCTAssertEqual(finished?.lines.map(\.text), [
            "We decided to keep notes on device.",
            "Wait.",
            "Hold on",
            "Yes"
        ])
        XCTAssertTrue(finished?.lines.allSatisfy { $0.speakerLabel == nil } == true)
        XCTAssertEqual(finished?.lines.map { TaktSpeakerTurns.displayName(for: $0) }, [
            "Speaker 1", "Speaker 1", "Speaker 1", "Speaker 1"
        ])
        XCTAssertFalse(finished?.lines.contains { TaktSpeakerTurns.displayName(for: $0).localizedCaseInsensitiveContains("Alex") } == true)
        XCTAssertEqual(Set(finished?.lines.map(\.turnIndex) ?? []), Set([0, 1, 2, 3]))
        XCTAssertEqual(finished?.speakerSense, .diarization)
        XCTAssertTrue(finished?.interpretation?.summary.contains("We decided to keep notes on device.") == true)
        XCTAssertEqual(finished?.interpretation?.decisions.first?.sourceLabel, "Said by Speaker 1 in this meeting")
    }

    func testAssistantKeepsVerbatimLanguageTagsFromTheEngine() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = ScriptedMeetingTranscriber(chunks: [
            TaktTranscriptChunk(text: "We decided to keep notes on device.", isFinal: true, language: "en"),
            TaktTranscriptChunk(text: "On décide de garder ça ici.", isFinal: true, language: "fr"),
            TaktTranscriptChunk(text: "vale, seguimos", isFinal: true, language: nil)
        ])
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_600) }
        )

        assistant.startListening(title: "Mixed language", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 3 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = await assistant.stopAndInterpret()

        XCTAssertEqual(finished?.lines.map(\.text), [
            "We decided to keep notes on device.",
            "On décide de garder ça ici.",
            "vale, seguimos"
        ])
        XCTAssertEqual(finished?.lines.map(\.language), ["en", "fr", nil])
        if let finished {
            XCTAssertEqual(
                TaktMeetingTools(meeting: finished).languagesPresent(),
                ["en", "fr", "und"]
            )
        }
        XCTAssertFalse(finished?.transcriptText.contains("We decide to keep that here") == true)
    }

    func testCasualWillIsNotADecision() {
        let meeting = meeting(title: "Chat", lines: ["We will see how it goes.", "I will be around."])
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        XCTAssertTrue(interpretation.decisions.isEmpty)
        XCTAssertTrue(interpretation.actions.isEmpty)
    }

    func testNegatedCuesAreNotDecisionsOrActions() {
        let meeting = meeting(
            title: "Hold",
            lines: [
                "We have not decided to ship.",
                "I disagreed with the March date.",
                "I will not send the recap tomorrow."
            ]
        )
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        XCTAssertTrue(interpretation.decisions.isEmpty)
        XCTAssertTrue(interpretation.actions.isEmpty)
        XCTAssertTrue(interpretation.summary.contains("No explicit decision, action, or question was captured."))
    }

    func testUnrelatedKnowledgeIsNotRemembered() {
        let unrelated = TaktKnowledgeCard(
            id: UUID(),
            topic: "Office snacks",
            note: "Buy oat milk on Thursdays.",
            meetingID: UUID(),
            learnedAt: Date(timeIntervalSince1970: 1_700_000_000),
            hitCount: 4
        )
        let meeting = meeting(
            title: "Launch review",
            lines: ["Checking the MagSafe listener ship date from last time."]
        )
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [unrelated])
        XCTAssertTrue(interpretation.remembered.isEmpty)
        XCTAssertFalse(interpretation.summary.contains("oat milk"))
    }

    func testSameMeetingCardsAreNotRetrievedAsMemory() {
        let meeting = meeting(title: "Launch review", lines: ["We decided to ship the MagSafe listener in March."])
        let own = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "We decided to ship the MagSafe listener in March.",
            meetingID: meeting.id,
            learnedAt: meeting.startedAt,
            hitCount: 1
        )
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [own])
        XCTAssertTrue(interpretation.remembered.isEmpty)
    }

    func testMidSentenceCanWeIsNotAQuestion() {
        XCTAssertFalse(TaktRootedMeetingInterpreter.isQuestion("I know who will own packaging."))
        XCTAssertTrue(TaktRootedMeetingInterpreter.isQuestion("Who will own packaging"))
        XCTAssertTrue(TaktRootedMeetingInterpreter.isQuestion("Can we ship in March?"))
    }

    func testAQuestionIsNotAnActionUnlessItAssignsWork() {
        XCTAssertFalse(TaktRootedMeetingInterpreter.isAction("Who will own the packaging?"))
        XCTAssertFalse(TaktRootedMeetingInterpreter.isAction("Who will send the recap tomorrow?"))
        XCTAssertTrue(TaktRootedMeetingInterpreter.isAction("Alex will send the legal note by Friday."))
        XCTAssertTrue(TaktRootedMeetingInterpreter.isAction("Action item: who will own packaging?"))
    }

    func testBlankTitlesStayUnique() {
        let first = TaktMeetingTitle.resolved("", startedAt: Date(timeIntervalSince1970: 10))
        let second = TaktMeetingTitle.resolved("  ", startedAt: Date(timeIntervalSince1970: 20))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasPrefix("Meeting "))
    }

    func testTurnsSplitOnALongPause() {
        let start = Date(timeIntervalSince1970: 100)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Hello", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Still me", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(8), text: "Someone else", isFinal: true)
        ]
        let grouped = TaktTranscriptTurns.assign(lines)
        XCTAssertEqual(grouped.map(\.turnIndex), [0, 0, 1])
        XCTAssertTrue(grouped.allSatisfy { $0.speakerLabel == nil })
    }

    func testDeleteRemovesMeetingKnowledgeAndAudio() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        var recorded = meeting(title: "Launch review", lines: ["We decided to ship in March."])
        recorded.audioFileName = store.makeAudioFileName(for: recorded.id)
        let audioURL = store.audioFileURL(named: recorded.audioFileName!)
        try Data("audio".utf8).write(to: audioURL)
        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: recorded, knowledge: [])
        recorded.interpretation = interpretation
        store.upsert(recorded)
        store.learn(from: recorded, interpretation: interpretation)
        store.upsertKnowledge(TaktKnowledgeCard(
            id: UUID(),
            topic: "Person",
            note: "Keep Alex",
            meetingID: nil,
            learnedAt: Date(),
            hitCount: 1,
            kind: .person,
            userEntered: true
        ))

        store.deleteMeeting(id: recorded.id)

        XCTAssertTrue(store.meetings.isEmpty)
        XCTAssertEqual(store.knowledge.map(\.note), ["Keep Alex"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testInProgressMeetingSurvivesReload() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: [
                TaktTranscriptChunk(text: "We decided to keep the tape.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_100) }
        )
        assistant.startListening(title: "", source: .iPhoneMicrophone, consentGranted: true)
        let unfinished = store.unfinishedMeetings
        XCTAssertEqual(unfinished.count, 1)
        XCTAssertNotNil(unfinished.first?.consentGrantedAt)
        XCTAssertTrue(unfinished.first?.title.hasPrefix("Meeting ") == true)

        let reloaded = TaktMeetingStore(directory: directory)
        XCTAssertEqual(reloaded.unfinishedMeetings.count, 1)
        let recovered = await TaktMeetingAssistant(
            store: reloaded,
            transcriber: ScriptedMeetingTranscriber(chunks: [
                TaktTranscriptChunk(text: "We decided to keep the tape.", isFinal: true)
            ]),
            diarizer: TaktNoOpMeetingDiarizer()
        ).interpretRecovered(reloaded.unfinishedMeetings[0])
        XCTAssertNotNil(recovered.endedAt)
        XCTAssertFalse(reloaded.unfinishedMeetings.contains(where: { $0.id == recovered.id }))
    }

    func testKnowledgeMergeKeepsDifferentKindsSeparate() {
        let extract = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "Ship in March.",
            meetingID: UUID(),
            learnedAt: Date(timeIntervalSince1970: 10),
            hitCount: 1,
            kind: .meetingExtract
        )
        let standing = TaktKnowledgeCard(
            id: UUID(),
            topic: "Launch review",
            note: "Ship in March.",
            meetingID: nil,
            learnedAt: Date(timeIntervalSince1970: 20),
            hitCount: 1,
            kind: .standingDecision,
            userEntered: true
        )

        let merged = TaktKnowledgeLearner.merge(existing: [extract], learned: [standing])

        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(Set(merged.map(\.kind)), Set([.meetingExtract, .standingDecision]))
    }

    func testInterpreterRetrievesUserEnteredKnowledge() {
        let person = TaktKnowledgeCard(
            id: UUID(),
            topic: "Alex Chen",
            note: "Alex owns packaging for the MagSafe listener.",
            meetingID: nil,
            learnedAt: Date(timeIntervalSince1970: 1_700_000_000),
            hitCount: 2,
            kind: .person,
            userEntered: true
        )
        let meeting = meeting(
            title: "Packaging",
            lines: ["Checking who owns packaging for the MagSafe listener."]
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [person])

        XCTAssertEqual(interpretation.remembered.map(\.text), [person.note])
        XCTAssertEqual(interpretation.remembered.first?.sourceLabel, "From your person")
    }

    func testDiscardRecoveredRemovesTheUnfinishedMeeting() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: ScriptedMeetingTranscriber(chunks: []),
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_200) }
        )
        assistant.startListening(title: "Standup", source: .iPhoneMicrophone, consentGranted: true)
        let unfinished = store.unfinishedMeetings[0]
        assistant.discardRecovered(unfinished)
        XCTAssertTrue(store.meetings.isEmpty)
        XCTAssertTrue(store.unfinishedMeetings.isEmpty)
    }

    func testCoachDeckUsesTalkingPointsThenSpeakerNote() {
        var preset = Preset(
            name: "Talk",
            segments: [
                Segment(title: "Open", durationSeconds: 60, speakerNote: "Welcome", talkingPoints: ["State the problem"]),
                Segment(title: "Close", durationSeconds: 30, speakerNote: "Ask for the round")
            ]
        )
        let deck = TaktCoachDeckBuilder.deck(from: preset)
        XCTAssertEqual(deck.slides[0].talkingPoints, ["State the problem"])
        XCTAssertEqual(deck.slides[1].talkingPoints, ["Ask for the round"])
        preset.segments[1].speakerNote = ""
        let fallback = TaktCoachDeckBuilder.deck(from: preset)
        XCTAssertEqual(fallback.slides[1].talkingPoints, ["Close"])
        XCTAssertEqual(
            TaktCoachDeckBuilder.spokenNote("Target ~1:20 — Open on the stakes."),
            "Open on the stakes."
        )
    }

    private func meeting(title: String, lines: [String]) -> TaktMeetingRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return TaktMeetingRecord(
            id: UUID(),
            title: title,
            startedAt: start,
            endedAt: start.addingTimeInterval(90),
            source: .iPhoneMicrophone,
            lines: lines.enumerated().map { index, text in
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(TimeInterval(index + 1)),
                    text: text,
                    isFinal: true
                )
            },
            interpretation: nil
        )
    }
}

private final class MagSafeHardwareProbe: @unchecked Sendable {
    var connected: Bool
    var currentInput: Bool
    var preferCount = 0

    init(connected: Bool, currentInput: Bool) {
        self.connected = connected
        self.currentInput = currentInput
    }

    var status: TaktMagSafeListenerStatus {
        TaktMagSafeListenerStatus(
            connected: connected,
            inputName: connected ? "Takt MagSafe Listener" : nil
        )
    }
}

private final class ScriptedMeetingTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]
    let recordingTranscript: String
    var preferMagSafeListener = false
    var recordedURL: URL?
    var didRequestStop = false
    var didTranscribeRecording = false
    private var continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation?

    init(chunks: [TaktTranscriptChunk], recordingTranscript: String = "") {
        self.chunks = chunks
        self.recordingTranscript = recordingTranscript
    }

    func transcriptStream(preferMagSafeListener: Bool, recordingURL: URL?) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        self.preferMagSafeListener = preferMagSafeListener
        recordedURL = recordingURL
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
        didRequestStop = true
        continuation?.finish()
        continuation = nil
    }

    func transcribeRecording(at url: URL) async throws -> String {
        didTranscribeRecording = true
        return recordingTranscript
    }
}

private struct ScriptedMeetingDiarizer: TaktMeetingDiarizing {
    let segments: [TaktTimedSpeaker]

    func prepare() async -> Bool { true }

    func diarize(samples: [Float]) async -> [TaktTimedSpeaker] { segments }
}
