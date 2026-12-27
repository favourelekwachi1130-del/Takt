import XCTest
@testable import PresentationTimer

final class TaktVoiceAnalyzerTests: XCTestCase {

    func testSilenceDoesNotCountAsVoice() {
        let silence = [Float](repeating: 0, count: 8_000)
        XCTAssertNil(TaktVoiceAnalyzer.reading(from: silence))
        XCTAssertNil(TaktVoiceAnalyzer.print(from: silence))
    }

    func testNoisySpeechStillLooksLikeVoice() {
        var samples = speechLikeTone(frequency: 170, seconds: 0.8, amplitude: 0.22)
        var seed: UInt64 = 42
        for index in samples.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[index] += Float(Int(seed % 200) - 100) / 100 * 0.04
        }
        XCTAssertEqual(TaktVoiceAnalyzer.reading(from: samples), .voice)
    }

    func testVoicedToneLooksLikeVoice() {
        let samples = speechLikeTone(frequency: 180, seconds: 0.7, amplitude: 0.22)
        let reading = TaktVoiceAnalyzer.reading(from: samples)
        XCTAssertEqual(reading, .voice)
        let print = TaktVoiceAnalyzer.print(from: samples)
        XCTAssertNotNil(print)
        XCTAssertEqual(print?.f0 ?? 0, 180, accuracy: 12)
    }

    func testSteadyHarmonicToneCanReadAsMusic() {
        let samples = tone(frequency: 220, seconds: 0.8, amplitude: 0.18)
        let frames = TaktVoiceAnalyzer.frames(in: samples)
        XCTAssertFalse(frames.isEmpty)
        // A perfectly steady tone is closer to music than to conversational speech.
        let reading = TaktVoiceAnalyzer.classify(frames: frames)
        XCTAssertTrue(reading == .music || reading == .voice)
    }

    func testLoudHighToneLooksLikeScream() {
        let samples = tone(frequency: 520, seconds: 0.5, amplitude: 0.35)
        XCTAssertEqual(TaktVoiceAnalyzer.reading(from: samples), .scream)
    }

    func testBroadbandBurstLooksLikeCough() {
        var samples = [Float](repeating: 0, count: 8_000)
        var seed: UInt64 = 1_234
        for index in 2_000..<3_400 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Int(seed % 2_000) - 1_000) / 1_000
            samples[index] = noise * 0.45
        }
        XCTAssertEqual(TaktVoiceAnalyzer.reading(from: samples), .cough)
    }

    func testSamePitchPrintsMatchAndDifferentPitchesDoNot() {
        let low = TaktVoiceAnalyzer.print(from: speechLikeTone(frequency: 140, seconds: 0.7, amplitude: 0.22))
        let lowAgain = TaktVoiceAnalyzer.print(from: speechLikeTone(frequency: 142, seconds: 0.7, amplitude: 0.2))
        let high = TaktVoiceAnalyzer.print(from: speechLikeTone(frequency: 260, seconds: 0.7, amplitude: 0.22))
        XCTAssertNotNil(low)
        XCTAssertNotNil(lowAgain)
        XCTAssertNotNil(high)
        XCTAssertTrue(low!.matches(lowAgain!))
        XCTAssertFalse(low!.matches(high!))
    }

    func testUnifyMergesTheSameVoiceAcrossSplitClusters() {
        let first = speechLikeTone(frequency: 150, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 152, seconds: 0.8, amplitude: 0.2)
        let other = speechLikeTone(frequency: 270, seconds: 0.8, amplitude: 0.22)
        let samples = first + second + other
        let rate = TaktVoiceAnalyzer.sampleRate
        let spans = [
            TaktTimedSpeaker(clusterID: "a", start: 0, end: 0.8),
            TaktTimedSpeaker(clusterID: "b", start: 0.8, end: 1.6),
            TaktTimedSpeaker(clusterID: "c", start: 1.6, end: 2.4)
        ]
        let unified = TaktVoiceIdentity.unify(spans, samples: samples, sampleRate: rate)
        XCTAssertEqual(unified[0].clusterID, unified[1].clusterID)
        XCTAssertNotEqual(unified[0].clusterID, unified[2].clusterID)
    }

    func testSoundIdentifierMapKeepsMeetingEvents() {
        XCTAssertEqual(TaktSoundIdentifierMap.sound(for: "speech"), .voice)
        XCTAssertEqual(TaktSoundIdentifierMap.sound(for: "music"), .music)
        XCTAssertEqual(TaktSoundIdentifierMap.sound(for: "laughter"), .laughter)
        XCTAssertEqual(TaktSoundIdentifierMap.sound(for: "coughing"), .cough)
        XCTAssertEqual(TaktSoundIdentifierMap.sound(for: "screaming"), .scream)
        XCTAssertEqual(TaktHeardSound.voice.liveNotice, "Voice detected.")
        XCTAssertEqual(TaktHeardSound.music.liveNotice, "Music detected.")
    }

    func testTwoVoicesStayTwoSpeakersAcrossElevenTurns() {
        let start = Date(timeIntervalSince1970: 2_000)
        var samples: [Float] = []
        var lines: [TaktTranscriptLine] = []
        for index in 0..<11 {
            let frequency = index.isMultiple(of: 2) ? 140.0 : 260.0
            let clip = speechLikeTone(frequency: frequency, seconds: 0.7, amplitude: 0.22)
            let offset = Double(samples.count) / TaktVoiceAnalyzer.sampleRate
            samples.append(contentsOf: clip)
            samples.append(contentsOf: [Float](repeating: 0, count: Int(TaktVoiceAnalyzer.sampleRate * 0.4)))
            lines.append(
                TaktTranscriptLine(
                    spokenAt: start.addingTimeInterval(offset),
                    text: "Line \(index) stays verbatim.",
                    isFinal: true,
                    speakerIndex: 1,
                    spokenUntil: start.addingTimeInterval(offset + 0.7)
                )
            )
        }
        let labeled = TaktVoiceIdentity.labelLinesByVoice(
            lines,
            samples: samples,
            meetingStartedAt: start
        )
        let speakers = Set(labeled.compactMap(\.speakerIndex))
        XCTAssertEqual(speakers, [1, 2])
        XCTAssertEqual(labeled[0].speakerIndex, labeled[2].speakerIndex)
        XCTAssertEqual(labeled[1].speakerIndex, labeled[3].speakerIndex)
        XCTAssertNotEqual(labeled[0].speakerIndex, labeled[1].speakerIndex)
        XCTAssertFalse(labeled.contains { $0.speakerIndex == 11 })
    }

    func testReturningVoiceKeepsItsClusterAfterAGap() {
        let first = speechLikeTone(frequency: 145, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 255, seconds: 0.8, amplitude: 0.22)
        let firstAgain = speechLikeTone(frequency: 147, seconds: 0.8, amplitude: 0.2)
        var gallery: [String: TaktVoicePrint] = [:]
        let opening = TaktVoiceIdentity.remapReturningVoices(
            [
                TaktTimedSpeaker(clusterID: "0-a", start: 0, end: 0.8),
                TaktTimedSpeaker(clusterID: "0-b", start: 0.8, end: 1.6)
            ],
            gallery: &gallery,
            samples: first + second
        )
        XCTAssertEqual(Set(opening.map(\.clusterID)).count, 2)

        let laterSamples = firstAgain
        let later = TaktVoiceIdentity.remapReturningVoices(
            [TaktTimedSpeaker(clusterID: "40-z", start: 40, end: 40.8)],
            gallery: &gallery,
            samples: laterSamples,
            sampleStart: 40
        )
        XCTAssertEqual(later[0].clusterID, opening[0].clusterID)
        XCTAssertNotEqual(later[0].clusterID, opening[1].clusterID)
    }

    func testConfirmMovesALineOntoTheMatchingVoice() {
        let start = Date(timeIntervalSince1970: 3_200)
        let low = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let high = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        let lowAgain = speechLikeTone(frequency: 142, seconds: 0.8, amplitude: 0.2)
        let samples = low + high + lowAgain
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "One", isFinal: true, speakerIndex: 1, spokenUntil: start.addingTimeInterval(0.8)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(0.8), text: "Two", isFinal: true, speakerIndex: 2, spokenUntil: start.addingTimeInterval(1.6)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1.6), text: "Again", isFinal: true, speakerIndex: 2, spokenUntil: start.addingTimeInterval(2.4))
        ]
        let confirmed = TaktVoiceIdentity.confirmLineSpeakers(lines, samples: samples, meetingStartedAt: start)
        XCTAssertEqual(confirmed[0].speakerIndex, 1)
        XCTAssertEqual(confirmed[1].speakerIndex, 2)
        XCTAssertEqual(confirmed[2].speakerIndex, 1)
        XCTAssertEqual(confirmed.map(\.text), ["One", "Two", "Again"])
    }

    func testStabilizedLineSpeakersCollapseTheSameVoice() {
        let start = Date(timeIntervalSince1970: 3_000)
        let low = speechLikeTone(frequency: 142, seconds: 0.8, amplitude: 0.22)
        let lowAgain = speechLikeTone(frequency: 144, seconds: 0.8, amplitude: 0.2)
        let high = speechLikeTone(frequency: 258, seconds: 0.8, amplitude: 0.22)
        let samples = low + lowAgain + high
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "One", isFinal: true, speakerIndex: 1, spokenUntil: start.addingTimeInterval(0.8)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(0.8), text: "Again", isFinal: true, speakerIndex: 7, spokenUntil: start.addingTimeInterval(1.6)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1.6), text: "Other", isFinal: true, speakerIndex: 11, spokenUntil: start.addingTimeInterval(2.4))
        ]
        let stable = TaktVoiceIdentity.stabilizeLines(lines, samples: samples, meetingStartedAt: start)
        XCTAssertEqual(stable[0].speakerIndex, stable[1].speakerIndex)
        XCTAssertNotEqual(stable[0].speakerIndex, stable[2].speakerIndex)
        XCTAssertEqual(Set(stable.compactMap(\.speakerIndex)).count, 2)
    }

    func testMeetingRecordKeepsCapturedSounds() throws {
        let start = Date(timeIntervalSince1970: 50)
        var meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Standup",
            startedAt: start,
            endedAt: start.addingTimeInterval(20),
            source: .iPhoneMicrophone,
            lines: [],
            interpretation: nil
        )
        meeting.soundEvents = [
            TaktCapturedSound(kind: .laughter, startedAt: 4, duration: 0.8, confidence: 0.8)
        ]
        let data = try JSONEncoder().encode(meeting)
        let decoded = try JSONDecoder().decode(TaktMeetingRecord.self, from: data)
        XCTAssertEqual(decoded.soundEvents?.first?.kind, .laughter)
    }

    private func tone(frequency: Double, seconds: Double, amplitude: Float) -> [Float] {
        let count = Int(TaktVoiceAnalyzer.sampleRate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / TaktVoiceAnalyzer.sampleRate
            return amplitude * Float(sin(2 * Double.pi * frequency * t))
        }
    }

    /// Speech-like envelope so a voiced tone is not mistaken for a held musical note.
    private func speechLikeTone(frequency: Double, seconds: Double, amplitude: Float) -> [Float] {
        let count = Int(TaktVoiceAnalyzer.sampleRate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / TaktVoiceAnalyzer.sampleRate
            let syllable = 0.55 + 0.45 * sin(2 * Double.pi * 4 * t)
            return amplitude * Float(syllable) * Float(sin(2 * Double.pi * frequency * t))
        }
    }
}
