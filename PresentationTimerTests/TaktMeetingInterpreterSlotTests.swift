import XCTest
@testable import PresentationTimer

@MainActor
final class TaktMeetingInterpreterSlotTests: XCTestCase {

    func testToolDispatcherReturnsVerbatimLinesAndSpeakers() {
        var recorded = bladeRunnerMeeting()
        recorded.lines = TaktSpeakerTurns.assign(recorded.lines)
        let dispatcher = TaktMeetingToolDispatcher(meeting: recorded, knowledge: [])

        XCTAssertEqual(
            Set(dispatcher.listTools().map(\.name)),
            Set(TaktMeetingToolName.allCases)
        )
        guard case .lines(let lines) = dispatcher.invoke(.messages) else {
            return XCTFail("messages should return verbatim lines")
        }
        XCTAssertEqual(lines.map(\.text), recorded.lines.map(\.text))
        XCTAssertEqual(lines.first?.text, "I've seen things you people wouldn't believe.")

        guard case .text(let transcript) = dispatcher.invoke(name: "fullVerbatimTranscript") else {
            return XCTFail("fullVerbatimTranscript should return joined speech")
        }
        XCTAssertTrue(transcript.contains("I've seen things you people wouldn't believe."))
        XCTAssertTrue(transcript.contains("Time to die."))
        XCTAssertFalse(transcript.contains("going to"))

        guard case .lines(let hits) = dispatcher.invoke(
            TaktMeetingToolCall(name: .search, arguments: ["phrase": "tears in rain"])
        ) else {
            return XCTFail("search should return matching verbatim lines")
        }
        XCTAssertEqual(hits.map(\.text), ["All those moments will be lost in time, like tears in rain."])

        guard case .speakers(let speakers) = dispatcher.invoke(.speakers) else {
            return XCTFail("speakers should return anonymous labels")
        }
        XCTAssertTrue(speakers.allSatisfy { $0.label.hasPrefix("Speaker ") })
        XCTAssertTrue(speakers.allSatisfy { !$0.userNamed })
    }

    func testUngroundedModelNotesAreRejectedAndRootedInterpreterRuns() async {
        let meeting = bladeRunnerMeeting()
        let invented = TaktCitedNote(
            text: "They decided to leave Earth.",
            sourceID: UUID().uuidString,
            sourceLabel: "Said by Deckard in this meeting"
        )
        let child = ScriptedChildInterpreter(
            capability: .localChildModelReady,
            output: TaktMeetingModelOutput(
                interpretation: TaktMeetingInterpretation(
                    summary: "A model summary that invents a decision.",
                    decisions: [invented],
                    actions: [],
                    openQuestions: [],
                    remembered: [],
                    generatedAt: meeting.endedAt ?? meeting.startedAt
                )
            )
        )
        let slot = TaktMeetingInterpreterSlot(child: child)

        let result = await slot.interpret(meeting: meeting, knowledge: [])
        let rooted = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(result.interpretation.summary, rooted.summary)
        XCTAssertEqual(result.interpretation.decisions.map(\.text), rooted.decisions.map(\.text))
        XCTAssertFalse(result.interpretation.summary.contains("leave Earth"))
        XCTAssertTrue(result.proposedKnowledge.isEmpty)
        XCTAssertNil(
            TaktMeetingInterpretationGate.accept(
                child.output,
                meeting: meeting,
                knowledge: []
            )
        )
    }

    func testFallbackInterpreterKeepsBladeRunnerRootedQuotes() async {
        let meeting = bladeRunnerMeeting()
        let slot = TaktMeetingInterpreterSlot()

        XCTAssertEqual(slot.capability, .localChildModelNotInstalled)
        XCTAssertEqual(slot.capability.userFacingStatus, "On-device interpretation")
        XCTAssertFalse(slot.capability.userFacingStatus.localizedCaseInsensitiveContains("Grok"))

        let result = await slot.interpret(meeting: meeting, knowledge: [])

        XCTAssertTrue(result.interpretation.summary.contains("I've seen things you people wouldn't believe."))
        XCTAssertTrue(result.interpretation.summary.contains("Attack ships on fire off the shoulder of Orion."))
        XCTAssertTrue(result.interpretation.summary.contains("All those moments will be lost in time, like tears in rain."))
        XCTAssertTrue(result.interpretation.summary.contains("Time to die."))
        XCTAssertTrue(result.interpretation.decisions.isEmpty)
        XCTAssertTrue(result.interpretation.summary.contains("No explicit decision, action, or question was captured."))
        XCTAssertTrue(result.interpretation.summary.contains("What happened:"))
        XCTAssertTrue(result.interpretation.summary.contains("opened with"))
        XCTAssertTrue(result.interpretation.summary.contains("closed with"))
        XCTAssertFalse(result.interpretation.summary.localizedCaseInsensitiveContains("Deckard"))
    }

    func testGroundedModelNotesAreAcceptedWhenTheyCiteACapturedLine() async {
        var meeting = bladeRunnerMeeting()
        meeting.lines = TaktSpeakerTurns.assign(meeting.lines)
        let line = meeting.lines[0]
        let cited = TaktCitedNote(
            text: line.text,
            sourceID: line.id.uuidString,
            sourceLabel: TaktRootedMeetingInterpreter.saidLabel(for: line)
        )
        let child = ScriptedChildInterpreter(
            capability: .localChildModelReady,
            output: TaktMeetingModelOutput(
                interpretation: TaktMeetingInterpretation(
                    summary: "The room said: \(line.text)",
                    decisions: [],
                    actions: [],
                    openQuestions: [],
                    remembered: [],
                    generatedAt: meeting.endedAt ?? meeting.startedAt
                ),
                proposedKnowledge: [
                    TaktKnowledgeCard(
                        id: UUID(),
                        topic: meeting.title,
                        note: line.text,
                        meetingID: meeting.id,
                        learnedAt: meeting.startedAt,
                        hitCount: 1
                    ),
                    TaktKnowledgeCard(
                        id: UUID(),
                        topic: meeting.title,
                        note: "Invented standing order that was never spoken.",
                        meetingID: meeting.id,
                        learnedAt: meeting.startedAt,
                        hitCount: 1
                    )
                ]
            )
        )
        _ = cited
        let slot = TaktMeetingInterpreterSlot(child: child)
        let result = await slot.interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(result.interpretation.summary, "The room said: \(line.text)")
        XCTAssertEqual(result.proposedKnowledge.map(\.note), [line.text])
    }

    func testKnowledgeIsWrittenOnlyFromGroundedNotes() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        var meeting = bladeRunnerMeeting()
        meeting.lines = TaktSpeakerTurns.assign(meeting.lines)
        let groundedLine = TaktTranscriptLine(
            spokenAt: meeting.startedAt.addingTimeInterval(20),
            text: "We decided to keep every line of this recording.",
            isFinal: true,
            speakerIndex: 1
        )
        meeting.lines.append(groundedLine)
        meeting.interpretation = TaktMeetingInterpretation(
            summary: "We decided to keep every line of this recording.",
            decisions: [
                TaktCitedNote(
                    text: groundedLine.text,
                    sourceID: groundedLine.id.uuidString,
                    sourceLabel: "Said by Speaker 1 in this meeting"
                ),
                TaktCitedNote(
                    text: "Invented decision that was never spoken.",
                    sourceID: UUID().uuidString,
                    sourceLabel: "Said by Speaker 1 in this meeting"
                )
            ],
            actions: [],
            openQuestions: [],
            remembered: [],
            generatedAt: meeting.endedAt ?? meeting.startedAt
        )

        store.upsert(meeting)
        store.learn(from: meeting, interpretation: meeting.interpretation!)

        XCTAssertEqual(store.knowledge.map(\.note), ["We decided to keep every line of this recording."])
        XCTAssertFalse(store.knowledge.contains { $0.note.contains("Invented") })
    }

    func testUnavailableChildModelFallsBackWithoutClaimingAModelIsPresent() async {
        let meeting = bladeRunnerMeeting()
        let child = ScriptedChildInterpreter(
            capability: .localChildModelFailed,
            output: TaktMeetingModelOutput(
                interpretation: TaktMeetingInterpretation(
                    summary: "Should not be used.",
                    decisions: [],
                    actions: [],
                    openQuestions: [],
                    remembered: [],
                    generatedAt: meeting.startedAt
                )
            )
        )
        let slot = TaktMeetingInterpreterSlot(child: child)
        let result = await slot.interpret(meeting: meeting, knowledge: [])
        let rooted = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(slot.capability, .localChildModelFailed)
        XCTAssertTrue(slot.capability.usesRootedInterpreter)
        XCTAssertEqual(result.interpretation.summary, rooted.summary)
        XCTAssertFalse(result.interpretation.summary.contains("Should not be used."))
    }

    func testStopAndInterpretPublishesHonestProgressThenPersists() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let transcriber = DelayedRecordingTranscriber(
            chunks: [
                TaktTranscriptChunk(text: "I've seen things you people wouldn't believe.", isFinal: true),
                TaktTranscriptChunk(text: "Time to die.", isFinal: true)
            ],
            recordingTranscript: "I've seen things you people wouldn't believe. Time to die.",
            delayNanoseconds: 180
        )
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: transcriber,
            diarizer: TaktNoOpMeetingDiarizer(),
            now: { Date(timeIntervalSince1970: 1_800_000_700) }
        )

        assistant.startListening(title: "Blade Runner", source: .iPhoneMicrophone, consentGranted: true)
        for _ in 0..<40 where assistant.liveLines.count < 2 {
            try? await Task.sleep(for: .milliseconds(25))
        }

        let stopTask = Task { await assistant.stopAndInterpret() }
        for _ in 0..<40 where !assistant.isFinishing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(assistant.isFinishing)
        XCTAssertEqual(assistant.stopPhase.progressCopy?.isEmpty, false)
        XCTAssertTrue(
            assistant.stopPhase == .finishingTranscript
                || assistant.stopPhase == .sensingSpeakers
                || assistant.stopPhase == .interpreting
        )

        let finished = await stopTask.value
        XCTAssertNotNil(finished)
        XCTAssertFalse(assistant.isFinishing)
        XCTAssertEqual(assistant.stopPhase, .idle)
        XCTAssertEqual(store.meetings.first?.id, finished?.id)
        XCTAssertNotNil(store.meetings.first?.endedAt)
        XCTAssertNotNil(store.meetings.first?.interpretation)
        XCTAssertTrue(finished?.interpretation?.summary.contains("I've seen things you people wouldn't believe.") == true)
        XCTAssertTrue(finished?.interpretation?.summary.contains("Time to die.") == true)
        XCTAssertEqual(assistant.interpreterCapability, .localChildModelNotInstalled)

        let second = await assistant.stopAndInterpret()
        XCTAssertEqual(second?.id, finished?.id)
    }

    func testRetryInterpretationReRunsFromTheStoredVerbatimTranscript() async {
        let store = TaktMeetingStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        var meeting = bladeRunnerMeeting()
        meeting.interpretation = nil
        meeting.audioFileName = nil
        store.upsert(meeting)
        let assistant = TaktMeetingAssistant(
            store: store,
            transcriber: DelayedRecordingTranscriber(chunks: [], recordingTranscript: ""),
            diarizer: TaktNoOpMeetingDiarizer()
        )

        XCTAssertNil(store.meetings.first?.interpretation)
        let retried = await assistant.retryInterpretation(meeting)

        XCTAssertNotNil(retried.interpretation)
        XCTAssertTrue(retried.interpretation?.summary.contains("I've seen things you people wouldn't believe.") == true)
        XCTAssertTrue(retried.interpretation?.summary.contains("Time to die.") == true)
        XCTAssertEqual(store.meetings.first?.interpretation?.summary, retried.interpretation?.summary)
        XCTAssertFalse(assistant.isFinishing)
    }

    func testStopProgressCopyStaysHonest() {
        XCTAssertEqual(TaktMeetingStopPhase.finishingTranscript.progressCopy, "Finishing the transcript…")
        XCTAssertEqual(TaktMeetingStopPhase.interpreting.progressCopy, "Interpreting what was said…")
        XCTAssertNil(TaktMeetingStopPhase.idle.progressCopy)
    }

    private func bladeRunnerMeeting() -> TaktMeetingRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let texts = [
            "I've seen things you people wouldn't believe.",
            "Attack ships on fire off the shoulder of Orion.",
            "All those moments will be lost in time, like tears in rain.",
            "Time to die."
        ]
        return TaktMeetingRecord(
            id: UUID(),
            title: "Blade Runner",
            startedAt: start,
            endedAt: start.addingTimeInterval(80),
            source: .iPhoneMicrophone,
            lines: texts.enumerated().map { index, text in
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(TimeInterval((index + 1) * 15)),
                    text: text,
                    isFinal: true,
                    language: "en"
                )
            },
            interpretation: nil
        )
    }
}

private struct ScriptedChildInterpreter: TaktLocalChildMeetingInterpreting {
    var capability: TaktMeetingInterpreterCapability
    var output: TaktMeetingModelOutput

    func interpret(request: TaktMeetingInterpretationRequest) async throws -> TaktMeetingModelOutput {
        _ = request.dispatcher.invoke(.messages)
        _ = request.tools.fullVerbatimTranscript()
        return output
    }
}

private final class DelayedRecordingTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]
    let recordingTranscript: String
    let delayMilliseconds: UInt64
    private var continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation?

    init(
        chunks: [TaktTranscriptChunk],
        recordingTranscript: String,
        delayNanoseconds: UInt64 = 0
    ) {
        self.chunks = chunks
        self.recordingTranscript = recordingTranscript
        self.delayMilliseconds = delayNanoseconds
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
        if delayMilliseconds > 0 {
            try await Task.sleep(for: .milliseconds(delayMilliseconds))
        }
        return recordingTranscript
    }
}
