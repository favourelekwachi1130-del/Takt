import XCTest
@testable import PresentationTimer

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
        XCTAssertTrue(interpretation.decisions.allSatisfy { $0.sourceLabel == "Said in this meeting" })
        XCTAssertEqual(interpretation.generatedAt, meeting.endedAt)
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
        let assistant = TaktMeetingAssistant(store: store, transcriber: ScriptedMeetingTranscriber(chunks: []))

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
        let assistant = TaktMeetingAssistant(store: store, transcriber: ScriptedMeetingTranscriber(chunks: []))

        assistant.startListening(title: "Standup", source: .magSafeListener, consentGranted: true)

        XCTAssertFalse(assistant.isListening)
        XCTAssertEqual(
            assistant.lastError,
            "The MagSafe listener is not connected. Attach it, or listen with the iPhone microphone."
        )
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
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )

        assistant.startListening(title: "Privacy review", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 2 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let finished = assistant.stopAndInterpret()

        XCTAssertEqual(finished?.lines.map(\.text), [
            "We decided to keep notes on device.",
            "I will send the recap tomorrow."
        ])
        XCTAssertEqual(finished?.interpretation?.decisions.first?.text, "We decided to keep notes on device.")
        XCTAssertEqual(store.knowledge.map(\.note).sorted(), [
            "I will send the recap tomorrow.",
            "We decided to keep notes on device."
        ])
        XCTAssertFalse(assistant.isListening)
        XCTAssertFalse(transcriber.preferMagSafeListener)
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

private final class ScriptedMeetingTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]
    var preferMagSafeListener = false

    init(chunks: [TaktTranscriptChunk]) {
        self.chunks = chunks
    }

    func transcriptStream(preferMagSafeListener: Bool) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        self.preferMagSafeListener = preferMagSafeListener
        return AsyncThrowingStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }
        }
    }
}
