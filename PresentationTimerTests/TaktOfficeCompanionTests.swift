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
    }

    func testOfficeMeetingInterpreterRunsAndKeepsCitedActions() async {
        let meeting = meeting(
            lines: [
                ("We decided to ship the listener in March.", "Priya"),
                ("Alex will send the legal note by Friday.", "Priya"),
            ]
        )
        let child = TaktOfficeMeetingInterpreter(yourName: "Alex")
        XCTAssertEqual(child.capability, .localChildModelReady)
        let slot = TaktMeetingInterpreterSlot(child: child)
        let result = await slot.interpret(meeting: meeting, knowledge: [])
        XCTAssertEqual(result.interpretation.actions.map(\.text), ["Alex will send the legal note by Friday."])
        XCTAssertTrue(result.interpretation.summary.contains("Assigned to Alex: Alex will send the legal note by Friday."))
        XCTAssertTrue(result.interpretation.decisions.allSatisfy {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        })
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
