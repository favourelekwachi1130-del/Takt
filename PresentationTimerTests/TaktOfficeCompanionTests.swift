import XCTest
@testable import PresentationTimer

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
