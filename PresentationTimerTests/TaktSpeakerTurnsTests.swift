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

    func testManyPausesDoNotInventACrowd() {
        let start = Date(timeIntervalSince1970: 100)
        let lines = (0..<10).map { index in
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(Double(index) * 4),
                text: "Line \(index) from the same conversation.",
                isFinal: true
            )
        }

        let grouped = TaktSpeakerTurns.assign(lines)

        XCTAssertEqual(Set(grouped.compactMap(\.speakerIndex)), [1])
        XCTAssertEqual(grouped.map(\.turnIndex), Array(0..<10))
    }

    func testUncoveredClusterLinesKeepTheLastSpeaker() {
        let start = Date(timeIntervalSince1970: 300)
        let lines = [
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Kickoff is Monday.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(8), text: "Still the same person.", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(16), text: "And again after a gap.", isFinal: true)
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "cluster-a", start: 0.5, end: 1.4)
        ]

        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)

        XCTAssertEqual(grouped.map(\.speakerIndex), [1, 1, 1])
        XCTAssertEqual(Set(grouped.compactMap(\.speakerIndex)).count, 1)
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
        XCTAssertEqual(grouped[0].text, "Both talking")
    }

    func testPauseOverlapKeepsTheWordsAndDoesNotInventASpeaker() {
        let start = Date(timeIntervalSince1970: 520)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start,
                text: "Both talking at once",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(1.1),
                overlap: true
            )
        ]
        let grouped = TaktSpeakerTurns.assign(lines)
        XCTAssertTrue(grouped[0].overlap)
        XCTAssertNil(grouped[0].speakerIndex)
        XCTAssertEqual(grouped[0].text, "Both talking at once")
        XCTAssertEqual(TaktSpeakerTurns.displayName(for: grouped[0]), "Overlap")
    }

    func testSpeakerChangeInsideALineKeepsTheWordsTogether() {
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

    func testMajorityVoiceKeepsALineWithOneSpeaker() {
        let start = Date(timeIntervalSince1970: 700)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start,
                text: "Speaker one keeps this whole sentence.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(3)
            )
        ]
        let segments = [
            TaktTimedSpeaker(clusterID: "a", start: 0, end: 2.4),
            TaktTimedSpeaker(clusterID: "b", start: 2.4, end: 3.2)
        ]
        let grouped = TaktSpeakerTurns.assign(lines, meetingStartedAt: start, segments: segments)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].text, "Speaker one keeps this whole sentence.")
        XCTAssertEqual(grouped[0].speakerIndex, 1)
        XCTAssertFalse(grouped[0].overlap)
    }

    func testAnonymousMapNeverKeepsAPersonNameAsTheLabel() {
        var map: [String: Int] = [:]
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Jordan", map: &map), 1)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Jordan", map: &map), 1)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "Sam", map: &map), 2)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "speaker-2", map: &map), 2)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "speaker-1", map: &map), 1)
        XCTAssertEqual(TaktSpeakerTurns.anonymousIndex(for: "later-window", map: &map), 3)
        XCTAssertEqual(
            TaktSpeakerTurns.displayName(speakerLabel: nil, speakerIndex: map["Jordan"], turnIndex: 0),
            "Speaker 1"
        )
    }
}
