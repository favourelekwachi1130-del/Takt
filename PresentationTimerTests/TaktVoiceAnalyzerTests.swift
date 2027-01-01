import XCTest
@testable import PresentationTimer

final class TaktVoiceAnalyzerTests: XCTestCase {

    func testSilenceDoesNotCountAsVoice() {
        let silence = [Float](repeating: 0, count: 8_000)
        XCTAssertNil(TaktVoiceAnalyzer.reading(from: silence))
        XCTAssertNil(TaktVoiceAnalyzer.print(from: silence))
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
        let raised = TaktVoiceAnalyzer.print(from: speechLikeTone(frequency: 178, seconds: 0.7, amplitude: 0.22))
        XCTAssertNotNil(raised)
        XCTAssertTrue(low!.matches(raised!), "The same speaker can lift pitch without becoming a new person.")
        XCTAssertFalse(raised!.matches(high!))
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

    func testPauseLinesFromTwoVoicesBecomeTwoSpeakers() {
        let start = Date(timeIntervalSince1970: 20)
        let first = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        let firstAgain = speechLikeTone(frequency: 142, seconds: 0.8, amplitude: 0.2)
        let samples = first + second + firstAgain
        let lines = [
            TaktTranscriptLine(
                spokenAt: start,
                text: "We should ship in March.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(0.8)
            ),
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(0.8),
                text: "March works for me.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(1.6)
            ),
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(1.6),
                text: "I will send the recap.",
                isFinal: true,
                spokenUntil: start.addingTimeInterval(2.4)
            )
        ]

        let labeled = TaktVoiceIdentity.assignSpeakers(lines, samples: samples, meetingStartedAt: start)

        XCTAssertEqual(labeled[0].speakerIndex, 1)
        XCTAssertEqual(labeled[1].speakerIndex, 2)
        XCTAssertEqual(labeled[2].speakerIndex, 1)
        XCTAssertEqual(Set(labeled.compactMap(\.speakerIndex)).count, 2)
    }

    func testGalleryKeepsTwoPodcastVoicesAtSpeakerOneAndTwo() {
        let first = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        let firstAgain = speechLikeTone(frequency: 142, seconds: 0.8, amplitude: 0.2)
        let secondAgain = speechLikeTone(frequency: 258, seconds: 0.8, amplitude: 0.21)
        var gallery = TaktSpeakerGallery()
        XCTAssertEqual(gallery.identify(TaktVoiceAnalyzer.print(from: first)!), 1)
        XCTAssertEqual(gallery.identify(TaktVoiceAnalyzer.print(from: second)!), 2)
        XCTAssertEqual(gallery.identify(TaktVoiceAnalyzer.print(from: firstAgain)!), 1)
        XCTAssertEqual(gallery.identify(TaktVoiceAnalyzer.print(from: secondAgain)!), 2)
        XCTAssertEqual(gallery.speakerCount, 2)
    }

    func testStabilizeKeepsBackAndForthAtTwoSpeakers() {
        let start = Date(timeIntervalSince1970: 40)
        let first = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        let firstRaised = speechLikeTone(frequency: 176, seconds: 0.8, amplitude: 0.2)
        let secondAgain = speechLikeTone(frequency: 255, seconds: 0.8, amplitude: 0.21)
        let samples = first + second + firstRaised + secondAgain
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Did you see that clip?", isFinal: true, spokenUntil: start.addingTimeInterval(0.8)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(0.8), text: "Yeah, wild.", isFinal: true, spokenUntil: start.addingTimeInterval(1.6)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1.6), text: "I still cannot believe it.", isFinal: true, spokenUntil: start.addingTimeInterval(2.4)),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(2.4), text: "Same here.", isFinal: true, spokenUntil: start.addingTimeInterval(3.2))
        ]
        var gallery = TaktSpeakerGallery()
        let labeled = TaktVoiceIdentity.stabilize(
            lines,
            samples: samples,
            meetingStartedAt: start,
            gallery: &gallery
        )

        XCTAssertEqual(labeled.map(\.speakerIndex), [1, 2, 1, 2])
        XCTAssertEqual(Set(labeled.compactMap(\.speakerIndex)), [1, 2])
        XCTAssertEqual(gallery.speakerCount, 2)
    }

    func testRemapClustersKeepsATwoPersonPodcastAtSpeakerOneAndTwo() {
        let first = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        let firstAgain = speechLikeTone(frequency: 142, seconds: 0.8, amplitude: 0.2)
        let secondAgain = speechLikeTone(frequency: 258, seconds: 0.8, amplitude: 0.21)
        var gallery = TaktSpeakerGallery()
        let firstWindow = TaktVoiceIdentity.remapClusters(
            [
                TaktTimedSpeaker(clusterID: "win1-a", start: 0, end: 0.8),
                TaktTimedSpeaker(clusterID: "win1-b", start: 0.8, end: 1.6)
            ],
            samples: first + second,
            gallery: &gallery
        )
        let secondWindow = TaktVoiceIdentity.remapClusters(
            [
                TaktTimedSpeaker(clusterID: "win2-c", start: 1.6, end: 2.4),
                TaktTimedSpeaker(clusterID: "win2-d", start: 2.4, end: 3.2)
            ],
            samples: firstAgain + secondAgain,
            sampleStart: 1.6,
            gallery: &gallery
        )

        XCTAssertEqual(Set(firstWindow.map(\.clusterID)), ["speaker-1", "speaker-2"])
        XCTAssertEqual(Set(secondWindow.map(\.clusterID)), ["speaker-1", "speaker-2"])
        XCTAssertEqual(gallery.speakerCount, 2)
    }

    func testLeftoverClusterDoesNotMintSpeakerThreeAfterTwoVoices() {
        let first = speechLikeTone(frequency: 140, seconds: 0.8, amplitude: 0.22)
        let second = speechLikeTone(frequency: 260, seconds: 0.8, amplitude: 0.22)
        var gallery = TaktSpeakerGallery()
        _ = gallery.identify(TaktVoiceAnalyzer.print(from: first)!)
        _ = gallery.identify(TaktVoiceAnalyzer.print(from: second)!)
        let remapped = TaktVoiceIdentity.remapClusters(
            [TaktTimedSpeaker(clusterID: "99-orphan", start: 0, end: 0.2)],
            samples: [Float](repeating: 0, count: 3_200),
            gallery: &gallery
        )

        XCTAssertEqual(remapped.map(\.clusterID), ["speaker-2"])
        XCTAssertEqual(gallery.speakerCount, 2)
    }

    func testLaughterBurstsAreHeardAsLaughter() {
        let count = Int(TaktVoiceAnalyzer.sampleRate * 1.2)
        let samples = (0..<count).map { index -> Float in
            let t = Double(index) / TaktVoiceAnalyzer.sampleRate
            let burst = max(0, sin(2 * Double.pi * 6 * t))
            return Float(burst * sin(2 * Double.pi * 280 * t)) * 0.28
        }
        XCTAssertEqual(TaktVoiceAnalyzer.reading(from: samples), .laughter)
        let events = TaktMeetingSoundScan.events(in: samples)
        XCTAssertTrue(events.contains { $0.kind == .laughter })
    }

    func testTwoSimultaneousPitchesCountAsOverlap() {
        let first = speechLikeTone(frequency: 145, seconds: 0.8, amplitude: 0.2)
        let second = speechLikeTone(frequency: 250, seconds: 0.8, amplitude: 0.2)
        let mixed = zip(first, second).map { max(-1, min(1, $0 + $1)) }
        XCTAssertTrue(TaktOverlapSense.isOverlap(mixed))
        XCTAssertFalse(TaktOverlapSense.spans(in: mixed).isEmpty)
        XCTAssertFalse(TaktOverlapSense.isOverlap(first))
    }

    func testSoundScanKeepsALiveLaughAndAddsAMissedOne() {
        let live = [
            TaktCapturedSound(kind: .laughter, startedAt: 1.0, duration: 0.6, confidence: 0.8)
        ]
        let scanned = [
            TaktCapturedSound(kind: .laughter, startedAt: 1.1, duration: 0.5, confidence: 0.7),
            TaktCapturedSound(kind: .cough, startedAt: 4.0, duration: 0.3, confidence: 0.7)
        ]
        let merged = TaktMeetingSoundScan.merge(live, scanned)
        XCTAssertEqual(merged.map(\.kind), [.laughter, .cough])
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
