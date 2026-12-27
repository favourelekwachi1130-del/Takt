import XCTest
@testable import PresentationTimer

final class TaktSpeakerTurnsTests: XCTestCase {

    func testPauseTurnsSplitOnALongGapAndStayAnonymous() {
        let start = Date(timeIntervalSince1970: 100)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Hello", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Still going", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(8), text: "Next turn", isFinal: true)
        ]

        let grouped = TaktSpeakerTurns.assign(lines)

        XCTAssertEqual(grouped.map(\.turnIndex), [0, 0, 1])
        XCTAssertEqual(grouped.map(\.speakerIndex), [1, 1, 1])
        XCTAssertEqual(grouped.map { TaktSpeakerTurns.displayName(for: $0) }, [
            "Speaker 1", "Speaker 1", "Speaker 1"
        ])
        XCTAssertTrue(grouped.allSatisfy { $0.speakerLabel == nil })
    }

    func testInterjectionsStayAsTheirOwnTurnsAndAreNotDropped() {
        let start = Date(timeIntervalSince1970: 200)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "We should ship in March.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(0.6), text: "Wait.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1.1), text: "Hold on", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1.6), text: "Yes", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(2.2), text: "March still works.", isFinal: true)
        ]

        let grouped = TaktSpeakerTurns.assign(lines)

        XCTAssertEqual(grouped.map(\.text), [
            "We should ship in March.",
            "Wait.",
            "Hold on",
            "Yes",
            "March still works."
        ])
        XCTAssertEqual(grouped.map(\.turnIndex), [0, 1, 2, 3, 4])
        XCTAssertTrue(TaktSpeakerTurns.isInterjection("Wait."))
        XCTAssertTrue(TaktSpeakerTurns.isInterjection("hold on"))
        XCTAssertTrue(TaktSpeakerTurns.isInterjection("Yes"))
        XCTAssertFalse(TaktSpeakerTurns.isInterjection("We should ship in March."))
    }

    func testDiarizationClustersBecomeAnonymousSpeakerLabels() {
        let start = Date(timeIntervalSince1970: 300)
        let lines = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Kickoff is Monday.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(2), text: "Wait.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(4), text: "Monday works.", isFinal: true)
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "cluster-a", start: 0.5, end: 1.4),
            TaktTimedSpeaker(clusterID: "cluster-b", start: 1.8, end: 2.3),
            TaktTimedSpeaker(clusterID: "cluster-a", start: 3.5, end: 4.5)
        ]

        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)

        XCTAssertEqual(grouped.map(\.speakerIndex), [1, 2, 1])
        XCTAssertEqual(grouped.map { TaktSpeakerTurns.displayName(for: $0) }, [
            "Speaker 1", "Speaker 2", "Speaker 1"
        ])
        XCTAssertEqual(grouped.map(\.turnIndex), [0, 1, 2])
        XCTAssertTrue(grouped.allSatisfy { $0.speakerLabel == nil })
    }

    func testClusterIdsThatLookLikeNamesAreNeverAutoAssigned() {
        let start = Date(timeIntervalSince1970: 400)
        let lines = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "I will send the recap.", isFinal: true)
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "Alice Chen", start: 0.2, end: 1.5)
        ]

        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)

        XCTAssertNil(grouped[0].speakerLabel)
        XCTAssertEqual(grouped[0].speakerIndex, 1)
        XCTAssertEqual(TaktSpeakerTurns.displayName(for: grouped[0]), "Speaker 1")
        XCTAssertFalse(TaktSpeakerTurns.displayName(for: grouped[0]).localizedCaseInsensitiveContains("Alice"))
    }

    func testUserTypedNameWinsOverAnonymousLabel() {
        var line = TaktTranscriptLine(
            spokenAt: Date(timeIntervalSince1970: 10),
            text: "Agreed.",
            isFinal: true,
            speakerLabel: "Riley",
            speakerIndex: 2,
            turnIndex: 1
        )
        XCTAssertEqual(TaktSpeakerTurns.displayName(for: line), "Riley")

        line.speakerLabel = nil
        XCTAssertEqual(TaktSpeakerTurns.displayName(for: line), "Speaker 2")
    }

    func testInterpreterCitesAnonymousSpeakersAndKeepsInterjectionsInTheTranscript() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Launch review",
            startedAt: start,
            endedAt: start.addingTimeInterval(90),
            source: .iPhoneMicrophone,
            lines: [
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(1),
                    text: "We decided to ship the listener in March.",
                    isFinal: true
                ),
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(2),
                    text: "Wait.",
                    isFinal: true
                ),
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(4),
                    text: "Who will own packaging?",
                    isFinal: true
                )
            ],
            interpretation: nil
        )
        meeting.lines = TaktSpeakerTurns.assign(
            meeting.lines,
            meetingStartedAt: start,
            segments: [
                TaktTimedSpeaker(clusterID: "s0", start: 0.5, end: 1.4),
                TaktTimedSpeaker(clusterID: "s1", start: 1.7, end: 2.3),
                TaktTimedSpeaker(clusterID: "s0", start: 3.4, end: 4.6)
            ]
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertEqual(meeting.lines.map(\.text), [
            "We decided to ship the listener in March.",
            "Wait.",
            "Who will own packaging?"
        ])
        XCTAssertEqual(interpretation.decisions.first?.sourceLabel, "Said by Speaker 1 in this meeting")
        XCTAssertEqual(interpretation.openQuestions.first?.sourceLabel, "Asked by Speaker 1 in this meeting")
        XCTAssertTrue(interpretation.summary.contains("We decided to ship the listener in March."))
        XCTAssertFalse(interpretation.summary.localizedCaseInsensitiveContains("Alice"))
        XCTAssertFalse(interpretation.decisions.contains { $0.text == "Wait." })
        XCTAssertTrue(meeting.lines.contains { $0.text == "Wait." })
        XCTAssertTrue(meeting.lines.allSatisfy { $0.speakerLabel == nil })
    }

    func testOverlappingWindowsKeepTheSameAnonymousSpeaker() {
        let first = TaktSpeakerTurns.stitch(
            existing: [],
            incoming: [
                TaktTimedSpeaker(clusterID: "a", start: 0, end: 12),
                TaktTimedSpeaker(clusterID: "b", start: 12.4, end: 18)
            ],
            windowStart: 0
        )
        let second = TaktSpeakerTurns.stitch(
            existing: first,
            incoming: [
                TaktTimedSpeaker(clusterID: "x", start: 0, end: 3.2),
                TaktTimedSpeaker(clusterID: "y", start: 8, end: 14)
            ],
            windowStart: 16
        )

        XCTAssertEqual(first.map(\.clusterID), ["0-a", "0-b"])
        XCTAssertEqual(second[0].clusterID, "0-b")
        XCTAssertNotEqual(second[1].clusterID, "0-a")
        XCTAssertNotEqual(second[1].clusterID, "0-b")
        XCTAssertEqual(second[0].start, 16, accuracy: 0.001)
        XCTAssertTrue(second.allSatisfy { !$0.clusterID.localizedCaseInsensitiveContains("Alice") })
    }

    func testOverlappingVoicesStayUnlabeled() {
        let start = Date(timeIntervalSince1970: 500)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(1),
                text: "Both talking",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(2)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "a", start: 0.8, end: 2.1),
            TaktTimedSpeaker(clusterID: "b", start: 0.9, end: 2.0)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertTrue(grouped[0].overlap)
        XCTAssertNil(grouped[0].speakerIndex)
        XCTAssertEqual(TaktSpeakerTurns.displayName(for: grouped[0]), "Overlap")
    }

    func testSpeakerChangeInsideALineKeepsTheLineWhole() {
        let start = Date(timeIntervalSince1970: 600)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(0),
                text: "Monday works wait no",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(4)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "a", start: 0, end: 2),
            TaktTimedSpeaker(clusterID: "b", start: 2, end: 4)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].text, "Monday works wait no")
        XCTAssertTrue(grouped[0].overlap)
        XCTAssertNil(grouped[0].speakerIndex)
    }

    func testWholeLineSpeakerOverlapUsesTheFullSpan() {
        let start = Date(timeIntervalSince1970: 700)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(0.2),
                text: "Kickoff is Monday morning.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(2.4)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "a", start: 0, end: 2.5),
            TaktTimedSpeaker(clusterID: "b", start: 3.0, end: 4.0)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].speakerIndex, 1)
        XCTAssertFalse(grouped[0].overlap)
    }

    func testElevenPauseTurnsStayOneSpeakerWithoutVoiceClusters() {
        let start = Date(timeIntervalSince1970: 900)
        let lines = (0..<11).map { index in
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(Double(index) * 4),
                text: "Turn \(index) stays in the meeting.",
                isFinal: true
            )
        }
        let grouped = TaktSpeakerTurns.assign(lines)
        XCTAssertEqual(grouped.map(\.turnIndex), Array(0..<11))
        XCTAssertEqual(Set(grouped.compactMap(\.speakerIndex)), [1])
        XCTAssertFalse(grouped.contains { TaktSpeakerTurns.displayName(for: $0) == "Speaker 11" })
    }

    func testALineTheDiarizerMissedKeepsThePreviousSpeaker() {
        let start = Date(timeIntervalSince1970: 1_000)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(1),
                text: "Kickoff is Monday.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(2)
            ),
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(8),
                text: "The same person continues.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(9)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "cluster-a", start: 0.5, end: 2.2)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertEqual(grouped.map(\.speakerIndex), [1, 1])
        XCTAssertEqual(grouped.map(\.turnIndex), [0, 1])
    }

    func testAssignDropsAStaleSpeakerIndexWhenTheClusterChanges() {
        let start = Date(timeIntervalSince1970: 1_100)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(1),
                text: "Kickoff is Monday.",
                isFinal: true,
                speakerIndex: 9,
                spokenUntil: start.addingTimeInterval(2)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "cluster-a", start: 0.5, end: 2.2)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertEqual(grouped[0].speakerIndex, 1)
    }

    func testRebuildTurnsSplitsASpeakerChangeThatSharedATurn() {
        let start = Date(timeIntervalSince1970: 1_200)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Kickoff is Monday.", isFinal: true, speakerIndex: 1, turnIndex: 0),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Monday works.", isFinal: true, speakerIndex: 2, turnIndex: 0)
        ]
        let rebuilt = TaktSpeakerTurns.rebuildTurns(lines)
        XCTAssertEqual(rebuilt.map(\.turnIndex), [0, 1])
        XCTAssertEqual(rebuilt.map(\.speakerIndex), [1, 2])
    }

    func testMissingSpeakerIndexDoesNotBecomeTheTurnNumber() {
        XCTAssertEqual(
            TaktSpeakerTurns.displayName(speakerLabel: nil, speakerIndex: nil, turnIndex: 10),
            "Speaker 1"
        )
    }

    func testAnonymousMapNeverKeepsAPersonNameAsTheLabel() {
        var map: [String: Int] = [:]
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Jordan", map: &map), 1)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Jordan", map: &map), 1)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Sam", map: &map), 2)
        XCTAssertEqual(
            TaktSpeakerTurns.displayName(speakerLabel: nil, speakerIndex: map["Jordan"], turnIndex: 0),
            "Speaker 1"
        )
    }
}
