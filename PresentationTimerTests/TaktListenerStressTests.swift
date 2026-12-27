import XCTest
@testable import PresentationTimer

final class TaktListenerStressTests: XCTestCase {

    func testWordErrorAndSoundHitScoring() {
        XCTAssertEqual(
            TaktTranscriptAccuracy.wordErrorRate(reference: "ship the listener", hypothesis: "ship the listener"),
            0,
            accuracy: 0.001
        )
        let hits = TaktListenerStress.soundHits(expected: [.voice, .cough], heard: [.voice])
        XCTAssertEqual(hits.hitRate, 0.5, accuracy: 0.001)
        XCTAssertEqual(hits.missed, [.cough])
    }

    func testDSPStressSuiteKeepsVoicesAndCatchesSounds() {
        let report = TaktListenerStressRunner.runDSP()
        print(report.text)
        XCTAssertFalse(report.scores.isEmpty)

        let byName = Dictionary(uniqueKeysWithValues: report.scores.map { ($0.scenario, $0) })
        XCTAssertEqual(byName["silence"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(byName["one-voice"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(byName["two-voices"]?.speakerStability ?? 0, 0.99)
        XCTAssertGreaterThanOrEqual(byName["returning-voice"]?.speakerStability ?? 0, 0.99)
        XCTAssertEqual(byName["cough"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(byName["scream"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(byName["music"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(byName["noisy-voice"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(byName["laughter"]?.soundHitRate ?? 0, 1, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(byName["one-voice"]?.speakerStability ?? 0, 0.99)
        let overlap = TaktListenerStress.dspScenarios().first { $0.name == "overlap" }
        XCTAssertNotNil(overlap)
        XCTAssertFalse(TaktOverlapSense.spans(in: overlap?.samples ?? []).isEmpty)
    }

    func testSynthesizedSpeechStressIfVoicesExist() async throws {
        try XCTSkipIf(
            ProcessInfo.processInfo.environment["TAKT_CI_SKIP_SYNTH"] == "1",
            "Synthesized speech stress runs in the Mac stress loop, not on CI."
        )
        let voices = TaktSpeechFixtureRenderer.distinctEnglishVoices()
        try XCTSkipIf(voices.isEmpty, "No on-device English speech voice is installed.")

        let full = ProcessInfo.processInfo.environment["TAKT_STRESS_FULL"] == "1"
        executionTimeAllowance = full ? 600 : 90
        let report = await TaktListenerStressRunner.runSynthesizedSpeech(transcribe: full)
        print(report.text)
        XCTAssertFalse(report.scores.isEmpty)

        let synthesisFailed = report.scores.allSatisfy { score in
            score.notes.contains { $0.hasPrefix("Speech synthesis failed") }
        }
        if synthesisFailed, !full {
            throw XCTSkip("On-device speech synthesis produced no audio on this simulator.")
        }

        for score in report.scores {
            XCTAssertFalse(
                score.notes.contains { $0.hasPrefix("Speech synthesis failed") },
                score.notes.joined(separator: " ")
            )
            XCTAssertGreaterThanOrEqual(score.soundHitRate, 0.5, score.summaryLine)
            if full, let wer = score.wordErrorRate {
                XCTAssertLessThan(wer, 0.65, score.summaryLine)
            }
            if score.scenario.contains("two-voices") || score.scenario.contains("returning") {
                XCTAssertGreaterThan(score.speakerStability, 0.3, score.summaryLine)
            }
        }
    }
}
