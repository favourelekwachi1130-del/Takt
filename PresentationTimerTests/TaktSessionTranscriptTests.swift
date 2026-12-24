import XCTest
@testable import PresentationTimer

final class TaktSessionTranscriptTests: XCTestCase {

    func testSessionKeepsOpeningWindowsWhenLaterWindowsArrive() {
        var session = TaktSessionTranscript()
        session.appendFinal("I've seen things you people wouldn't believe.")
        session.appendFinal("Attack ships on fire off the shoulder of Orion.")
        session.setPartial("All those moments will be lost in time, like tears in rain.")
        session.commitPartial()

        XCTAssertEqual(session.finals, [
            "I've seen things you people wouldn't believe.",
            "Attack ships on fire off the shoulder of Orion.",
            "All those moments will be lost in time, like tears in rain."
        ])
        XCTAssertTrue(session.finalizedText.contains("I've seen things"))
        XCTAssertTrue(session.finalizedText.contains("tears in rain"))
    }

    func testPartialWindowDoesNotReplaceEarlierFinals() {
        var session = TaktSessionTranscript()
        session.appendFinal("The opening line of the meeting.")
        session.setPartial("only the last window")

        XCTAssertEqual(session.finals, ["The opening line of the meeting."])
        XCTAssertEqual(session.partial, "only the last window")
        XCTAssertTrue(session.liveText.contains("The opening line of the meeting."))
        XCTAssertTrue(session.liveText.contains("only the last window"))
    }

    func testPreferredRecordingTranscriptWinsOverATrailingLiveWindow() {
        let live = "Time to die."
        let recording = "I've seen things you people wouldn't believe. All those moments will be lost in time, like tears in rain. Time to die."

        XCTAssertEqual(
            TaktSessionTranscript.preferred(live: live, recording: recording),
            recording
        )
        XCTAssertTrue(
            TaktSessionTranscript.preferred(live: live, recording: recording)
                .contains("I've seen things")
        )
    }

    func testChunkPlanCoversEightySecondsFromTheStart() {
        let sampleRate = 16_000.0
        let sampleCount = Int(sampleRate * 80)
        let ranges = TaktAudioChunkPlan.ranges(
            sampleCount: sampleCount,
            sampleRate: sampleRate,
            windowSeconds: TaktAudioChunkPlan.liveWindowSeconds,
            overlapSeconds: TaktAudioChunkPlan.liveOverlapSeconds
        )

        XCTAssertFalse(ranges.isEmpty)
        XCTAssertEqual(ranges.first?.lowerBound, 0)
        XCTAssertEqual(ranges.last?.upperBound, sampleCount)
        XCTAssertTrue(TaktAudioChunkPlan.coversEntireCapture(ranges, sampleCount: sampleCount))
        XCTAssertGreaterThan(ranges.count, 1)
        XCTAssertNotEqual(ranges.first, ranges.last)
    }

    func testSuffixOnlyWindowWouldFailTheEightySecondCoverageCheck() {
        let sampleCount = 16_000 * 80
        let trailing = [sampleCount - 16_000 * 12..<sampleCount]
        XCTAssertFalse(TaktAudioChunkPlan.coversEntireCapture(trailing, sampleCount: sampleCount))
    }

    func testConfirmedDeltaAppendsGrowthAndDoesNotDropThePrefix() {
        var last = ""
        XCTAssertEqual(
            TaktConfirmedTranscriptDelta.consume(confirmed: "I've seen things", lastConfirmed: &last),
            "I've seen things"
        )
        XCTAssertEqual(
            TaktConfirmedTranscriptDelta.consume(
                confirmed: "I've seen things you people wouldn't believe.",
                lastConfirmed: &last
            ),
            "you people wouldn't believe."
        )
        XCTAssertEqual(last, "I've seen things you people wouldn't believe.")
    }

    func testStopRemainderUsesTheFullSessionWhenLiveOnlyHasTheTail() {
        let delta = TaktConfirmedTranscriptDelta.remainder(
            full: "Opening line. Middle line. Time to die.",
            lastConfirmed: "",
            liveText: "Time to die."
        )
        XCTAssertEqual(delta, "Opening line. Middle line. Time to die.")
    }

    func testInterpreterCitesAnEarlyDecisionFromAnEightySecondMeeting() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = TaktSessionTranscript.lines(
            from: "We decided to keep the recording on this iPhone. The room kept talking through the middle of the clip. Time to die.",
            startedAt: start,
            endedAt: start.addingTimeInterval(80)
        )
        let meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Blade Runner clip",
            startedAt: start,
            endedAt: start.addingTimeInterval(80),
            source: .iPhoneMicrophone,
            lines: lines,
            interpretation: nil
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: [])

        XCTAssertTrue(meeting.transcriptText.contains("We decided to keep the recording on this iPhone."))
        XCTAssertTrue(meeting.transcriptText.contains("Time to die."))
        XCTAssertEqual(
            interpretation.decisions.first?.text,
            "We decided to keep the recording on this iPhone."
        )
        XCTAssertTrue(interpretation.summary.contains("We decided to keep the recording on this iPhone."))
        XCTAssertTrue(meeting.lines.first?.text.contains("We decided to keep the recording on this iPhone.") == true)
        XCTAssertTrue(meeting.lines.last?.text.contains("Time to die.") == true)
        XCTAssertEqual(
            TaktMeetingTools(meeting: meeting).fullVerbatimTranscript(),
            meeting.transcriptText
        )
    }

    func testListenerCheckCopyIsHonestWhenTheAccessoryIsMissing() {
        let missing = TaktMagSafeListener.checkMessage(
            for: TaktMagSafeListenerStatus(connected: false, inputName: nil)
        )
        XCTAssertTrue(missing.contains("not connected"))
        XCTAssertTrue(missing.contains("iPhone microphone"))
        XCTAssertFalse(missing.localizedCaseInsensitiveContains("listening"))

        let present = TaktMagSafeListener.checkMessage(
            for: TaktMagSafeListenerStatus(connected: true, inputName: "Takt MagSafe Listener")
        )
        XCTAssertTrue(present.contains("connected"))
        XCTAssertTrue(present.contains("Takt MagSafe Listener"))
    }
}
