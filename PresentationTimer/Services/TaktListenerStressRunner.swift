import Foundation

/// Runs stress fixtures through sound sense, speaker identity, and, when the
/// local models load, file transcription and diarization.
enum TaktListenerStressRunner {
    static func runDSP() -> TaktStressReport {
        let scores = TaktListenerStress.dspScenarios().map { scenario -> TaktStressScore in
            let sounds = TaktListenerStress.detectSounds(in: scenario.samples)
            let raw = TaktListenerStress.spansFromTurns(scenario.turns)
            let identified = TaktVoiceIdentity.unify(raw, samples: scenario.samples)
            return TaktListenerStress.score(
                scenario: scenario,
                hypothesis: nil,
                heardSpans: identified,
                heardSounds: sounds
            )
        }
        return TaktStressReport(scores: scores)
    }

    static func runSynthesizedSpeech(
        transcribe: Bool = ProcessInfo.processInfo.environment["TAKT_STRESS_FULL"] == "1",
        transcriber: any TaktSpeechTranscribing = TaktSpeechEngines.makeDefault(),
        diarizer: any TaktMeetingDiarizing = TaktOnDeviceMeetingDiarizer()
    ) async -> TaktStressReport {
        let voices = TaktSpeechFixtureRenderer.distinctEnglishVoices(limit: 3)
        guard let first = voices.first else {
            return TaktStressReport(scores: [
                TaktStressScore(
                    scenario: "synthesized-speech",
                    wordErrorRate: nil,
                    speakerStability: 0,
                    soundHitRate: 0,
                    missedSounds: [.voice],
                    extraSounds: [],
                    notes: ["No on-device English speech voice is installed."]
                )
            ])
        }

        var scores: [TaktStressScore] = []
        scores.append(await scoreSpoken(
            name: "tts-one-voice",
            lines: [("a", "We should ship the listener in March.", first, 1.0)],
            transcribe: transcribe,
            transcriber: transcriber,
            diarizer: diarizer
        ))

        if voices.count >= 2 {
            scores.append(await scoreSpoken(
                name: "tts-two-voices",
                lines: [
                    ("a", "Kickoff is Monday morning.", voices[0], 0.92),
                    ("b", "Monday works for packaging.", voices[1], 1.12)
                ],
                transcribe: transcribe,
                transcriber: transcriber,
                diarizer: diarizer
            ))
            scores.append(await scoreSpoken(
                name: "tts-returning-voice",
                lines: [
                    ("a", "Please send the recap today.", voices[0], 1.0),
                    ("b", "I will send it after lunch.", voices[1], 1.08),
                    ("a", "Thank you, that helps.", voices[0], 1.0)
                ],
                transcribe: transcribe,
                transcriber: transcriber,
                diarizer: diarizer
            ))
        }

        scores.append(await scoreSpoken(
            name: "tts-noisy-room",
            lines: [("a", "The recording stayed on this iPhone.", first, 1.0)],
            noise: 0.04,
            transcribe: transcribe,
            transcriber: transcriber,
            diarizer: diarizer
        ))
        return TaktStressReport(scores: scores)
    }

    private static func scoreSpoken(
        name: String,
        lines: [(voiceKey: String, text: String, voice: TaktSpeechFixtureRenderer.VoicePick, pitch: Float)],
        noise: Float = 0,
        transcribe: Bool,
        transcriber: any TaktSpeechTranscribing,
        diarizer: any TaktMeetingDiarizing
    ) async -> TaktStressScore {
        var samples: [Float] = []
        var turns: [TaktStressTurn] = []
        do {
            for line in lines {
                let rendered = try await TaktSpeechFixtureRenderer.render(
                    text: line.text,
                    voiceIdentifier: line.voice.identifier,
                    pitch: line.pitch
                )
                let start = Double(samples.count) / TaktListenerStress.sampleRate
                samples.append(contentsOf: rendered)
                let end = Double(samples.count) / TaktListenerStress.sampleRate
                turns.append(TaktStressTurn(voiceKey: line.voiceKey, text: line.text, start: start, end: end))
                samples.append(contentsOf: [Float](repeating: 0, count: Int(TaktListenerStress.sampleRate * 0.35)))
            }
        } catch {
            return TaktStressScore(
                scenario: name,
                wordErrorRate: nil,
                speakerStability: 0,
                soundHitRate: 0,
                missedSounds: [.voice],
                extraSounds: [],
                notes: ["Speech synthesis failed: \(error.localizedDescription)"]
            )
        }

        if noise > 0 {
            var seed: UInt64 = 42
            for index in samples.indices {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                samples[index] += Float(Int(seed % 200) - 100) / 100 * noise
            }
        }

        let scenario = TaktStressScenario(
            name: name,
            referenceText: lines.map(\.text).joined(separator: " "),
            turns: turns,
            expectedSounds: [.voice],
            samples: samples
        )

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("takt-stress-\(name)-\(UUID().uuidString).caf")
        var hypothesis: String?
        var chunks: [TaktTranscriptChunk] = []
        var notes: [String] = []
        if transcribe {
            do {
                try TaktSpeechFixtureRenderer.writeCAF(samples, to: url)
                chunks = try await transcriber.transcribeRecordingLines(at: url)
                let text = chunks.map(\.text).joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    notes.append("The listening engine returned no words.")
                } else {
                    hypothesis = text
                }
            } catch {
                notes.append("Transcription skipped: \(error.localizedDescription)")
            }
            try? FileManager.default.removeItem(at: url)
        } else {
            notes.append("Transcription held for the full Mac stress loop.")
        }

        var spans = TaktListenerStress.spansFromTurns(turns)
        if transcribe, await diarizer.prepare() {
            let heard = await diarizer.diarize(samples: samples)
            if !heard.isEmpty {
                spans = heard
            } else {
                notes.append("Diarization returned no spans; scored fixture turns.")
            }
        } else if !transcribe {
            notes.append("Diarization held for the full Mac stress loop; scored fixture turns.")
        } else {
            notes.append("Diarization models were not loaded; scored fixture turns.")
        }
        let identified = TaktVoiceIdentity.unify(spans, samples: samples)
        let sounds = TaktListenerStress.detectSounds(in: samples)
        var score = TaktListenerStress.score(
            scenario: scenario,
            hypothesis: hypothesis,
            heardSpans: identified,
            heardSounds: sounds,
            chunks: chunks
        )
        score.notes.append(contentsOf: notes)
        return score
    }

    /// Scores each engine that can load. Used to rank production order.
    /// Does not invent word error rates when a model cannot run.
    static func runPerEngine(
        transcribe: Bool = ProcessInfo.processInfo.environment["TAKT_STRESS_FULL"] == "1"
    ) async -> TaktStressReport {
        let engines: [(TaktSpeechEngineKind, any TaktSpeechTranscribing)] = [
            (.speechAnalyzer, TaktSpeechAnalyzerTranscriber()),
            (.whisperKit, TaktWhisperKitTranscriber()),
            (.fluidAudio, TaktFluidAudioTranscriber()),
            (.appleOnDevice, TaktSpeechTranscriber())
        ]
        var allScores: [TaktStressScore] = []
        var loaded: [String: Bool] = [:]
        var measurements: [TaktSpeechEngineMeasurement] = []
        for (kind, transcriber) in engines {
            var didLoad = false
            if transcribe, let preparing = transcriber as? any TaktSpeechModelPreparing {
                do {
                    try await preparing.prepareModels()
                    didLoad = true
                } catch {
                    didLoad = false
                }
            } else if transcribe {
                didLoad = true
            }
            loaded[kind.rawValue] = didLoad
            let report = await runSynthesizedSpeech(
                transcribe: transcribe && didLoad,
                transcriber: transcriber
            )
            let tagged = report.scores.map { score -> TaktStressScore in
                var next = score
                next.engine = kind.rawValue
                if !didLoad, transcribe {
                    next.notes.append("Engine did not load on this device.")
                    next.wordErrorRate = nil
                }
                return next
            }
            allScores.append(contentsOf: tagged)
            let engineRows = TaktListenerStress.engineScores(from: tagged, loaded: [kind.rawValue: didLoad])
            if let row = engineRows.first, let wer = row.meanWordErrorRate, didLoad {
                measurements.append(
                    TaktSpeechEngineMeasurement(
                        kind: kind,
                        wordErrorRate: wer,
                        timedLineCoverage: row.timedLineCoverage,
                        speakerStability: row.speakerStability,
                        loaded: true
                    )
                )
            }
        }
        if !measurements.isEmpty {
            TaktSpeechEngineMeasurements.record(measurements)
        }
        return TaktStressReport(
            scores: allScores,
            engineScores: TaktListenerStress.engineScores(from: allScores, loaded: loaded)
        )
    }
}
