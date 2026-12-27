import XCTest
@testable import PresentationTimer

final class TaktDictationUpgradeTests: XCTestCase {

    func testChunkTimingKeepsEngineStartAndEnd() {
        let chunk = TaktTranscriptChunk(
            text: "We should ship on Friday.",
            isFinal: true,
            language: nil,
            audioOffset: 1.2,
            audioEnd: 3.8,
            confidence: 0.91
        )
        XCTAssertEqual(chunk.audioOffset ?? -1, 1.2, accuracy: 0.0001)
        XCTAssertEqual(chunk.audioEnd ?? -1, 3.8, accuracy: 0.0001)
        XCTAssertEqual(chunk.confidence ?? -1, 0.91, accuracy: 0.0001)
        XCTAssertTrue(chunk.hasAudioTimes)
        XCTAssertNil(chunk.language)

        let start = Date(timeIntervalSince1970: 20)
        let lines = TaktSessionTranscript.lines(
            from: [chunk],
            startedAt: start,
            endedAt: start.addingTimeInterval(10)
        )
        XCTAssertEqual(lines[0].spokenAt.timeIntervalSince(start), 1.2, accuracy: 0.01)
        XCTAssertEqual(lines[0].spokenUntil?.timeIntervalSince(start) ?? -1, 3.8, accuracy: 0.01)
        XCTAssertEqual(lines[0].text, "We should ship on Friday.")
    }

    func testWrongLanguageLaneDoesNotWinJustBecauseItReturnedText() {
        let english = TaktLocaleLaneResult(
            localeIdentifier: "en-US",
            text: "Kickoff is Monday morning.",
            meanConfidence: 0.86
        )
        let wrong = TaktLocaleLaneResult(
            localeIdentifier: "ja-JP",
            text: "キックオフは月曜日の朝です extra words",
            meanConfidence: 0.21
        )
        let winner = TaktLocaleLane.winner(from: [wrong, english])
        XCTAssertEqual(winner?.localeIdentifier, "en-US")
        XCTAssertTrue(TaktLocaleLane.rejects(wrong, against: [english]))
        XCTAssertNil(
            TaktLocaleLane.winner(from: [
                TaktLocaleLaneResult(localeIdentifier: "ja-JP", text: "returned text", meanConfidence: 0.2)
            ])
        )
    }

    func testSpeakerCountBoundOnATwoVoiceFixture() {
        let first = speechLike(frequency: 140, seconds: 0.8)
        let firstAgain = speechLike(frequency: 142, seconds: 0.8)
        let second = speechLike(frequency: 260, seconds: 0.8)
        let secondAgain = speechLike(frequency: 258, seconds: 0.8)
        let samples = first + firstAgain + second + secondAgain
        let spans = [
            TaktTimedSpeaker(clusterID: "1", start: 0.0, end: 0.8),
            TaktTimedSpeaker(clusterID: "3", start: 0.8, end: 1.6),
            TaktTimedSpeaker(clusterID: "2", start: 1.6, end: 2.4),
            TaktTimedSpeaker(clusterID: "4", start: 2.4, end: 3.2)
        ]
        let bounded = TaktVoiceIdentity.unify(spans, samples: samples)
        let speakers = Set(bounded.map(\.clusterID))
        XCTAssertEqual(speakers.count, 2)
        XCTAssertEqual(bounded[0].clusterID, bounded[1].clusterID)
        XCTAssertEqual(bounded[2].clusterID, bounded[3].clusterID)
        XCTAssertNotEqual(bounded[0].clusterID, bounded[2].clusterID)

        let returning = TaktListenerStress.returningVoice()
        let returningHeard = TaktVoiceIdentity.unify(
            TaktListenerStress.spansFromTurns(returning.turns),
            samples: returning.samples
        )
        XCTAssertGreaterThanOrEqual(
            TaktListenerStress.speakerStability(truth: returning.turns, heard: returningHeard),
            0.99
        )
    }

    func testTimedLineCoverageRequiresStartAndEnd() {
        let timed = TaktTranscriptChunk(
            text: "Hello",
            isFinal: true,
            audioOffset: 0,
            audioEnd: 0.8
        )
        let untimed = TaktTranscriptChunk(text: "Hello", isFinal: true)
        XCTAssertEqual(TaktListenerStress.timedLineCoverage([timed]), 1, accuracy: 0.001)
        XCTAssertEqual(TaktListenerStress.timedLineCoverage([untimed]), 0, accuracy: 0.001)
    }

    func testRereadRunsTheMeasureWinnersAndTheListeningEngine() {
        let availability = TaktSpeechEngineAvailability(
            fluidAudioLinked: true,
            whisperKitLinked: true,
            appleOnDeviceAvailable: true,
            speechAnalyzerAvailable: false,
            osMajorVersion: 17
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.rereadOrder(
                listened: .fluidAudio,
                preference: .automatic,
                availability: availability,
                measurements: []
            ),
            [.fluidAudio, .whisperKit]
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.rereadOrder(
                listened: .whisperKit,
                preference: .automatic,
                availability: availability,
                measurements: []
            ),
            [.whisperKit]
        )
    }

    func testWordEngineKeepsItsTextAndBorrowsSpeakerTimes() {
        let words = [
            TaktTranscriptChunk(
                text: "Kickoff is Monday morning.",
                isFinal: true,
                audioOffset: 0.2,
                audioEnd: 1.4
            )
        ]
        let speakers = [
            TaktTranscriptChunk(
                text: "different words stay unused",
                isFinal: true,
                audioOffset: 0.1,
                audioEnd: 1.6
            )
        ]
        let combined = TaktTranscriptAssembly.combine(
            words: words,
            timing: [],
            speakerTiming: speakers
        )
        XCTAssertEqual(combined.map(\.text), ["Kickoff is Monday morning."])
        XCTAssertEqual(combined[0].audioOffset ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(combined[0].audioEnd ?? -1, 1.4, accuracy: 0.0001)
    }

    private func speechLike(frequency: Double, seconds: Double) -> [Float] {
        let rate = TaktVoiceAnalyzer.sampleRate
        let count = Int(rate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / rate
            let syllable = 0.55 + 0.45 * sin(2 * Double.pi * 4 * t)
            return 0.22 * Float(syllable) * Float(sin(2 * Double.pi * frequency * t))
        }
    }
}
