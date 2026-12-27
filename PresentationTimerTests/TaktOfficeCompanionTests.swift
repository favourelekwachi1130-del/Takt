import XCTest
@testable import PresentationTimer

@MainActor
final class TaktOfficeCompanionTests: XCTestCase {
    func testTasksAssignedToYourNameAreListed() {
        var meeting = meeting(
            lines: [
                ("We decided to ship on Friday.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
                ("I will update the deck tomorrow.", "Alex"),
                ("Jordan will book the room.", "Jordan"),
            ]
        )
        meeting.interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        let tasks = TaktAssignedTaskFinder.tasks(in: [meeting], yourName: "Alex")
        XCTAssertEqual(tasks.map(\.text), [
            "Alex will send the legal note by Friday.",
            "I will update the deck tomorrow.",
        ])
        XCTAssertFalse(tasks.contains { $0.text.contains("Jordan") })
    }

    func testUnnamedSpeakerDoesNotBecomeYou() {
        var meeting = meeting(
            lines: [
                ("I will follow up with legal by Friday.", nil),
            ]
        )
        meeting.interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        XCTAssertTrue(TaktAssignedTaskFinder.tasks(in: [meeting], yourName: "Alex").isEmpty)
    }

    func testFoundationParserCitesCapturedLinesAndKeepsRootedActions() {
        var meeting = meeting(
            lines: [
                ("We decided to keep the recording on this iPhone.", "Priya"),
                ("Alex will send the recap tomorrow.", "Priya"),
            ]
        )
        let rooted = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        meeting.interpretation = rooted
        let raw = """
        SUMMARY: The room kept the recording on this iPhone.
        DECISION 1
        ACTION 2
        """
        let parsed = TaktFoundationMeetingParser.parse(raw, meeting: meeting, rooted: rooted)
        XCTAssertEqual(parsed?.decisions.map(\.text), ["We decided to keep the recording on this iPhone."])
        XCTAssertEqual(parsed?.actions.map(\.text), ["Alex will send the recap tomorrow."])
        XCTAssertTrue(parsed?.summary.contains("We decided to keep the recording on this iPhone.") == true)
        XCTAssertTrue(parsed?.decisions.allSatisfy { note in
            TaktMeetingInterpretationGate.isGroundedNote(note, in: meeting)
        } == true)
    }

    func testOfficeModelWritesAPitchFromSlideTextWithoutAppleIntelligence() async throws {
        await TaktOfficeModel.shared.prepare()
        XCTAssertTrue(TaktOfficeModel.shared.isReady)
        let brief = TaktPitchBrief(
            topic: "Takt",
            audience: "operators",
            slides: [
                TaktPitchSlide(index: 0, title: "Opening", text: "The room loses the last five minutes."),
                TaktPitchSlide(index: 1, title: "The ask", text: "Fund one rehearsal coach."),
            ],
            totalSeconds: 180
        )
        let deck = try await TaktOfficeComposer.composeDeck(for: brief)
        XCTAssertEqual(deck.slides.count, 2)
        XCTAssertTrue(deck.slides[0].hook.contains("last five minutes"))
        XCTAssertTrue(deck.slides[1].talkingPoints.contains { $0.contains("rehearsal coach") })
        XCTAssertTrue(deck.slides[1].hook.contains("rehearsal coach") || deck.slides[1].talkingPoints.contains { $0.contains("Fund one rehearsal coach") })
    }

    func testOfficeModelReadsADeckAndNamesAMissingAsk() {
        let read = TaktOfficeReasoner.read(deck: [
            TaktPitchSlide(index: 0, title: "Opening", text: "The room loses the last five minutes."),
            TaktPitchSlide(index: 1, title: "Proof", text: "Week-two return is 41%."),
        ])
        XCTAssertTrue(read.missingAsk)
        XCTAssertEqual(read.slides[1].numbers, ["41%"])
        XCTAssertTrue(read.headline.contains("ask"))
    }

    func testBriefingPutsADueTaskAheadOfAReadyTalk() {
        var meeting = meeting(
            lines: [
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        meeting.interpretation = TaktOfficeMeetingInterpreter(yourName: "Alex").interpret(meeting: meeting, knowledge: [])
        let briefing = TaktOfficeReasoner.briefing(
            meetings: [meeting],
            presets: [Preset.sample],
            recapNames: [],
            yourName: "Alex",
            unfinishedMeetingIDs: []
        )
        XCTAssertEqual(briefing.nextAction, .openMeetings)
        XCTAssertTrue(briefing.headline.localizedCaseInsensitiveContains("friday"))
        XCTAssertEqual(briefing.tasks.first?.duePhrase, "friday")
        XCTAssertTrue(briefing.followUp?.contains("Alex will send the legal note by Friday.") == true)
    }

    func testCatchUpInterpretsAFinishedMeetingWithoutARecap() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktMeetingStore(directory: directory)
        var meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        meeting.interpretation = nil
        store.upsert(meeting)
        await TaktOfficeModel.shared.catchUp(
            store: store,
            presets: [],
            recapNames: [],
            yourName: "Alex"
        )
        let saved = store.meetings.first { $0.id == meeting.id }
        XCTAssertNotNil(saved?.interpretation)
        XCTAssertTrue(saved?.interpretation?.summary.contains("Assigned to Alex:") == true)
        XCTAssertEqual(TaktOfficeModel.shared.briefing.nextAction, .openMeetings)
    }

    func testGroundingRejectsAnInventedNumber() {
        let slide = TaktPitchSlide(index: 0, title: "Retention", text: "Week-two return is 41%.")
        let dirty = TaktSlidePitch(
            index: 0,
            title: "Retention",
            role: .core,
            hook: "Land this: week-two return is 87%.",
            talkingPoints: ["Week-two return is 41%.", "Churn fell to 12%."],
            transition: ""
        )
        let grounded = TaktOfficeGrounding.ground(dirty, slide: slide)
        XCTAssertFalse(grounded.hook.contains("87%"))
        XCTAssertTrue(grounded.hook.contains("41%"))
        XCTAssertEqual(grounded.talkingPoints.filter { $0.contains("12%") }, [])
        XCTAssertTrue(grounded.talkingPoints.contains { $0.contains("41%") })
    }

    func testPitchKeepsARememberedLineOnlyWhenTheSlideOverlaps() async throws {
        var index = TaktOfficeIndex()
        index.ingest(
            knowledge: [
                TaktKnowledgeCard(
                    id: UUID(),
                    topic: "Launch review",
                    note: "Fund one rehearsal coach.",
                    meetingID: UUID(),
                    learnedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    hitCount: 1
                ),
                TaktKnowledgeCard(
                    id: UUID(),
                    topic: "Facilities",
                    note: "Jordan will book the room.",
                    meetingID: UUID(),
                    learnedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    hitCount: 1
                ),
            ]
        )
        let brief = TaktPitchBrief(
            topic: "Takt",
            slides: [
                TaktPitchSlide(index: 0, title: "The ask", text: "Fund one rehearsal coach."),
            ],
            totalSeconds: 60
        )
        let pitches = try await TaktOfficeRuntime.writePitch(for: brief, index: index)
        XCTAssertTrue(pitches[0].talkingPoints.contains { $0.contains("rehearsal coach") })
        XCTAssertFalse(pitches[0].talkingPoints.contains { $0.contains("Jordan") })
        XCTAssertFalse(pitches[0].hook.contains("87%"))
    }

    func testOfficeInterpreterReadsMeetingToolsAndStaysGrounded() {
        let meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        let request = TaktMeetingInterpretationRequest(meeting: meeting, knowledge: [])
        let interpretation = TaktOfficeRuntime.interpret(request: request, yourName: "Alex")
        XCTAssertEqual(interpretation.actions.map(\.text), ["Alex will send the legal note by Friday."])
        XCTAssertTrue(interpretation.summary.contains("Assigned to Alex:"))
        XCTAssertTrue(interpretation.decisions.allSatisfy {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        })
        XCTAssertTrue(interpretation.actions.allSatisfy {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        })
    }

    func testNearbyNameAssignsTheNextAction() {
        let meeting = meeting(
            lines: [
                ("Alex, the legal note is still open.", "Priya"),
                ("I will send the legal note by Friday.", "Priya"),
            ]
        )
        let request = TaktMeetingInterpretationRequest(meeting: meeting, knowledge: [])
        let interpretation = TaktOfficeRuntime.interpret(request: request, yourName: "Alex")
        XCTAssertTrue(interpretation.summary.contains("Assigned to Alex:"))
        XCTAssertTrue(interpretation.summary.contains("I will send the legal note by Friday."))
    }

    func testOfficeMeetingInterpreterRunsAndKeepsCitedActions() async {
        let meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        let child = TaktOfficeMeetingInterpreter(yourName: "Alex")
        XCTAssertEqual(child.capability, .officeRuntimeReady)
        let slot = TaktMeetingInterpreterSlot(child: child)
        let result = await slot.interpret(meeting: meeting, knowledge: [])
        XCTAssertEqual(result.interpretation.actions.map(\.text), ["Alex will send the legal note by Friday."])
        XCTAssertTrue(result.interpretation.summary.contains("Assigned to Alex: Alex will send the legal note by Friday."))
        XCTAssertTrue(result.interpretation.decisions.allSatisfy {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        })
    }

    func testGroundingRejectsAOneTokenOverlap() {
        XCTAssertFalse(
            TaktOfficeGrounding.overlaps(
                "The rehearsal will colonize Mars.",
                "Fund one rehearsal coach."
            )
        )
        XCTAssertTrue(
            TaktOfficeGrounding.overlaps(
                "Fund one rehearsal coach.",
                "Fund one rehearsal coach."
            )
        )
    }

    func testPassingMentionDoesNotAssignTheNextAction() {
        var meeting = meeting(
            lines: [
                ("Alex is late.", "Priya"),
                ("I will send the legal note by Friday.", "Priya"),
            ]
        )
        meeting.interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        XCTAssertTrue(TaktAssignedTaskFinder.tasks(in: [meeting], yourName: "Alex").isEmpty)
        let interpretation = TaktOfficeRuntime.interpret(
            request: TaktMeetingInterpretationRequest(meeting: meeting, knowledge: []),
            yourName: "Alex"
        )
        XCTAssertFalse(interpretation.summary.contains("Assigned to Alex:"))
    }

    func testNameMatchUsesWordBoundaries() {
        XCTAssertFalse(TaktAssignedTaskFinder.mentions("Alex", in: "Alexandra will send the recap."))
        XCTAssertTrue(TaktAssignedTaskFinder.mentions("Alex", in: "Alex will send the recap."))
    }

    func testInventedAssignmentAndDecisionLinesAreDropped() {
        let meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        let dirty = """
        Launch review lasted 1:30 with 2 captured lines.
        Decision: We decided to ship the listener in March.
        Decision: The board approved a Mars colony.
        Assigned to Alex: Alex will send the legal note by Friday.
        Assigned to Alex: Buy the Mars tickets.
        """
        let cleaned = TaktOfficeRuntime.groundedSummary(dirty, meeting: meeting, yourName: "Alex")
        XCTAssertTrue(cleaned.contains("Decision: We decided to ship the listener in March."))
        XCTAssertFalse(cleaned.contains("Mars colony"))
        XCTAssertTrue(cleaned.contains("Assigned to Alex: Alex will send the legal note by Friday."))
        XCTAssertFalse(cleaned.contains("Mars tickets"))
    }

    func testTwoDecksKeepSeparateSlideIndexIDs() {
        var index = TaktOfficeIndex()
        index.ingest(
            slides: [TaktPitchSlide(index: 0, title: "Opening", text: "The room loses the last five minutes.")],
            deckID: "deck-a"
        )
        index.ingest(
            slides: [TaktPitchSlide(index: 0, title: "Ask", text: "Fund one rehearsal coach.")],
            deckID: "deck-b"
        )
        XCTAssertEqual(index.chunkCount, 2)
    }

    func testSavedDeckKeepsOriginalSlideText() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = TaktOfficeDeckStore(directory: directory)
        let presetID = UUID()
        let presentation = TaktAnalyzedPresentation(
            sourceName: "Launch.pdf",
            slides: [
                TaktAnalyzedSlide(index: 0, title: "Opening", text: "The room loses the last five minutes."),
            ]
        )
        store.save(presetID: presetID, presentation: presentation)
        let reloaded = TaktOfficeDeckStore(directory: directory)
        XCTAssertEqual(reloaded.presentation(for: presetID)?.slides.first?.text, "The room loses the last five minutes.")
        XCTAssertEqual(reloaded.indexedSlides().first?.slides.first?.text, "The room loses the last five minutes.")
        try? FileManager.default.removeItem(at: directory)
    }

    func testOfficeWriterSpeaksTheSlideClaim() async throws {
        let brief = TaktPitchBrief(
            topic: "Takt",
            audience: "operators",
            slides: [
                TaktPitchSlide(index: 0, title: "Opening", text: "The room loses the last five minutes."),
                TaktPitchSlide(index: 1, title: "The ask", text: "Fund one rehearsal coach."),
            ],
            totalSeconds: 120
        )
        let pitches = try await TaktOfficeRuntime.writePitch(for: brief, index: TaktOfficeIndex())
        XCTAssertTrue(pitches[0].hook.contains("last five minutes"))
        XCTAssertTrue(pitches[1].hook.contains("rehearsal coach"))
        XCTAssertFalse(pitches[0].hook.contains("Open on this"))
        XCTAssertFalse(pitches[0].hook.contains("Land this"))
    }

    func testOfficeInterpreterCatchesAnImperativeAndDropsAnAnsweredQuestion() {
        let meeting = meeting(
            lines: [
                ("When do we ship the listener?", "Priya"),
                ("We decided to ship the listener in March.", "Priya"),
                ("Send the recap tomorrow.", "Jordan"),
            ]
        )
        let interpretation = TaktOfficeRuntime.interpret(
            request: TaktMeetingInterpretationRequest(meeting: meeting, knowledge: []),
            yourName: "Alex"
        )
        XCTAssertTrue(interpretation.actions.contains { $0.text == "Send the recap tomorrow." })
        XCTAssertTrue(interpretation.openQuestions.isEmpty)
        XCTAssertTrue(interpretation.actions.allSatisfy {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        })
        XCTAssertTrue(interpretation.summary.contains("Action: Send the recap tomorrow."))
    }

    func testFoundationInterpreterFallsBackWhenTheModelIsUnavailable() async {
        let meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("I will follow up with legal by Friday.", "Alex"),
            ]
        )
        let child = TaktFoundationMeetingInterpreter()
        let slot = TaktMeetingInterpreterSlot(child: child)
        let result = await slot.interpret(meeting: meeting, knowledge: [])
        let rooted = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])
        if child.capability != .localChildModelReady {
            XCTAssertEqual(result.interpretation.decisions.map(\.text), rooted.decisions.map(\.text))
            XCTAssertEqual(result.interpretation.actions.map(\.text), rooted.actions.map(\.text))
        } else {
            XCTAssertFalse(result.interpretation.summary.isEmpty)
            XCTAssertTrue(result.interpretation.decisions.allSatisfy {
                TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
            })
        }
    }

    private func meeting(lines: [(String, String?)]) -> TaktMeetingRecord {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let transcript = lines.enumerated().map { index, item in
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(TimeInterval(index * 4)),
                text: item.0,
                isFinal: true,
                speakerLabel: item.1,
                speakerIndex: index + 1,
                turnIndex: index
            )
        }
        return TaktMeetingRecord(
            id: UUID(),
            title: "Launch review",
            startedAt: start,
            endedAt: start.addingTimeInterval(90),
            source: .iPhoneMicrophone,
            lines: transcript,
            interpretation: nil,
            consentGrantedAt: start
        )
    }
}
