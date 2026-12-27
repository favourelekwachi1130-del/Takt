import Foundation

/// One timed speaker in a stress fixture. `voiceKey` is the ground-truth person,
/// never a name the app is allowed to invent.
struct TaktStressTurn: Equatable, Sendable {
    var voiceKey: String
    var text: String
    var start: TimeInterval
    var end: TimeInterval
}

/// A scored listening run: words, speakers, and non-speech sounds.
struct TaktStressScenario: Equatable, Sendable {
    var name: String
    var referenceText: String
    var turns: [TaktStressTurn]
    var expectedSounds: [TaktHeardSound]
    var samples: [Float]
}

struct TaktStressScore: Equatable, Sendable {
    var scenario: String
    var wordErrorRate: Double?
    var speakerStability: Double
    var soundHitRate: Double
    var missedSounds: [TaktHeardSound]
    var extraSounds: [TaktHeardSound]
    var notes: [String]
    /// Share of final lines that carry engine start and end times.
    var timedLineCoverage: Double
    /// Engine raw value when this score belongs to one listening path.
    var engine: String?

    init(
        scenario: String,
        wordErrorRate: Double?,
        speakerStability: Double,
        soundHitRate: Double,
        missedSounds: [TaktHeardSound],
        extraSounds: [TaktHeardSound],
        notes: [String],
        timedLineCoverage: Double = 0,
        engine: String? = nil
    ) {
        self.scenario = scenario
        self.wordErrorRate = wordErrorRate
        self.speakerStability = speakerStability
        self.soundHitRate = soundHitRate
        self.missedSounds = missedSounds
        self.extraSounds = extraSounds
        self.notes = notes
        self.timedLineCoverage = timedLineCoverage
        self.engine = engine
    }

    var summaryLine: String {
        let wer = wordErrorRate.map { String(format: "%.2f", $0) } ?? "n/a"
        let engineLabel = engine.map { " [\($0)]" } ?? ""
        return "\(scenario)\(engineLabel): WER \(wer)  timed \(String(format: "%.2f", timedLineCoverage))  speakers \(String(format: "%.2f", speakerStability))  sounds \(String(format: "%.2f", soundHitRate))"
    }
}

/// One engine's measured run across the stress fixtures.
struct TaktEngineStressScore: Equatable, Sendable {
    var engine: String
    var meanWordErrorRate: Double?
    var timedLineCoverage: Double
    var speakerStability: Double
    var loaded: Bool
}

struct TaktStressReport: Equatable, Sendable {
    var scores: [TaktStressScore]
    var engineScores: [TaktEngineStressScore]

    init(scores: [TaktStressScore], engineScores: [TaktEngineStressScore] = []) {
        self.scores = scores
        self.engineScores = engineScores
    }

    var text: String {
        var lines = ["Takt listener stress report"]
        lines.append(contentsOf: scores.map(\.summaryLine))
        if let mean = meanWordError {
            lines.append(String(format: "Mean WER %.2f", mean))
        }
        if !scores.isEmpty {
            let speakers = scores.map(\.speakerStability).reduce(0, +) / Double(scores.count)
            let sounds = scores.map(\.soundHitRate).reduce(0, +) / Double(scores.count)
            let timed = scores.map(\.timedLineCoverage).reduce(0, +) / Double(scores.count)
            lines.append(String(format: "Mean speaker stability %.2f", speakers))
            lines.append(String(format: "Mean sound hit rate %.2f", sounds))
            lines.append(String(format: "Mean timed-line coverage %.2f", timed))
        }
        for engine in engineScores {
            let wer = engine.meanWordErrorRate.map { String(format: "%.2f", $0) } ?? "n/a"
            lines.append(
                "Engine \(engine.engine): loaded \(engine.loaded)  WER \(wer)  timed \(String(format: "%.2f", engine.timedLineCoverage))  speakers \(String(format: "%.2f", engine.speakerStability))"
            )
        }
        return lines.joined(separator: "\n")
    }

    var meanWordError: Double? {
        let values = scores.compactMap(\.wordErrorRate)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

/// Builds fixtures, mixes rooms, and scores the listener. DSP fixtures run
/// without a speech model. Synthesized speech is added on Apple platforms.
enum TaktListenerStress {
    static let sampleRate = TaktVoiceAnalyzer.sampleRate

    static func dspScenarios() -> [TaktStressScenario] {
        [
            silence(),
            oneVoice(),
            twoVoices(),
            returningVoice(),
            overlap(),
            musicBed(),
            coughBurst(),
            screamBurst(),
            laughterBursts(),
            noisyVoice()
        ]
    }

    static func score(
        scenario: TaktStressScenario,
        hypothesis: String?,
        heardSpans: [TaktTimedSpeaker],
        heardSounds: [TaktHeardSound],
        chunks: [TaktTranscriptChunk] = [],
        engine: String? = nil
    ) -> TaktStressScore {
        let wer: Double?
        if let hypothesis, !scenario.referenceText.isEmpty {
            wer = TaktTranscriptAccuracy.wordErrorRate(
                reference: scenario.referenceText,
                hypothesis: hypothesis
            )
        } else {
            wer = nil
        }
        let speakers = speakerStability(truth: scenario.turns, heard: heardSpans)
        let sound = soundHits(expected: scenario.expectedSounds, heard: heardSounds)
        var notes: [String] = []
        if hypothesis == nil {
            notes.append("No transcript scored.")
        }
        if heardSpans.isEmpty, scenario.turns.count > 1 {
            notes.append("No speaker spans; stability used voice prints on the fixture turns.")
        }
        return TaktStressScore(
            scenario: scenario.name,
            wordErrorRate: wer,
            speakerStability: speakers,
            soundHitRate: sound.hitRate,
            missedSounds: sound.missed,
            extraSounds: sound.extra,
            notes: notes,
            timedLineCoverage: timedLineCoverage(chunks),
            engine: engine
        )
    }

    /// 1 when every final line has a start and an end from the engine.
    static func timedLineCoverage(_ chunks: [TaktTranscriptChunk]) -> Double {
        let finals = chunks.filter {
            $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !finals.isEmpty else { return 0 }
        let timed = finals.filter(\.hasAudioTimes)
        return Double(timed.count) / Double(finals.count)
    }

    /// Collapses per-scenario scores into one measured row per engine.
    static func engineScores(from scores: [TaktStressScore], loaded: [String: Bool]) -> [TaktEngineStressScore] {
        let engines = Array(Set(scores.compactMap(\.engine) + Array(loaded.keys))).sorted()
        return engines.map { engine in
            let rows = scores.filter { $0.engine == engine }
            let wers = rows.compactMap(\.wordErrorRate)
            let timed = rows.isEmpty ? 0 : rows.map(\.timedLineCoverage).reduce(0, +) / Double(rows.count)
            let speakers = rows.isEmpty ? 0 : rows.map(\.speakerStability).reduce(0, +) / Double(rows.count)
            return TaktEngineStressScore(
                engine: engine,
                meanWordErrorRate: wers.isEmpty ? nil : wers.reduce(0, +) / Double(wers.count),
                timedLineCoverage: timed,
                speakerStability: speakers,
                loaded: loaded[engine] ?? !rows.isEmpty
            )
        }
    }

    /// 1 means each true voice stayed one cluster and different voices stayed apart.
    static func speakerStability(truth: [TaktStressTurn], heard: [TaktTimedSpeaker]) -> Double {
        let speakers = Array(Set(truth.map(\.voiceKey))).sorted()
        guard speakers.count >= 1 else { return 1 }
        if heard.isEmpty {
            return speakers.count == 1 ? 1 : 0
        }

        var clustersForSpeaker: [String: Set<String>] = [:]
        var speakersForCluster: [String: Set<String>] = [:]
        for turn in truth {
            let overlapping = heard.filter { span in
                overlap(turn.start, turn.end, span.start, span.end) >= 0.2
            }
            let ids = Set(overlapping.map(\.clusterID))
            clustersForSpeaker[turn.voiceKey, default: []].formUnion(ids)
            for id in ids {
                speakersForCluster[id, default: []].insert(turn.voiceKey)
            }
        }

        var penalties = 0.0
        for speaker in speakers {
            let count = clustersForSpeaker[speaker]?.count ?? 0
            if count == 0 {
                penalties += 1
            } else if count > 1 {
                penalties += Double(count - 1)
            }
        }
        for (_, owners) in speakersForCluster where owners.count > 1 {
            penalties += Double(owners.count - 1)
        }
        let worst = Double(speakers.count + max(heard.map(\.clusterID).uniqueCount - 1, 0))
        return max(0, 1 - penalties / max(worst, 1))
    }

    static func soundHits(
        expected: [TaktHeardSound],
        heard: [TaktHeardSound]
    ) -> (hitRate: Double, missed: [TaktHeardSound], extra: [TaktHeardSound]) {
        let want = Set(expected)
        let got = Set(heard)
        if want.isEmpty {
            return (got.isEmpty ? 1 : 0, [], Array(got).sorted { $0.rawValue < $1.rawValue })
        }
        let hits = want.intersection(got)
        let missed = Array(want.subtracting(got)).sorted { $0.rawValue < $1.rawValue }
        let extra = Array(got.subtracting(want)).sorted { $0.rawValue < $1.rawValue }
        return (Double(hits.count) / Double(want.count), missed, extra)
    }

    /// Windowed DSP scan used when the live classifier is not running.
    static func detectSounds(in samples: [Float]) -> [TaktHeardSound] {
        let window = Int(sampleRate * 0.7)
        let hop = Int(sampleRate * 0.35)
        guard samples.count >= TaktVoiceAnalyzer.frameLength else { return [] }
        var found: [TaktHeardSound] = []
        var start = 0
        while start + TaktVoiceAnalyzer.frameLength <= samples.count {
            let end = min(samples.count, start + window)
            if let kind = TaktVoiceAnalyzer.reading(from: Array(samples[start..<end])),
               !found.contains(kind) {
                found.append(kind)
            }
            if end == samples.count { break }
            start += hop
        }
        return found
    }

    static func spansFromTurns(_ turns: [TaktStressTurn]) -> [TaktTimedSpeaker] {
        turns.enumerated().map { index, turn in
            TaktTimedSpeaker(
                clusterID: "turn-\(index)-\(turn.voiceKey)",
                start: turn.start,
                end: turn.end
            )
        }
    }

    static func silence() -> TaktStressScenario {
        TaktStressScenario(
            name: "silence",
            referenceText: "",
            turns: [],
            expectedSounds: [],
            samples: [Float](repeating: 0, count: Int(sampleRate * 1.2))
        )
    }

    static func oneVoice() -> TaktStressScenario {
        let samples = speechLike(frequency: 160, seconds: 1.1, amplitude: 0.22)
        return TaktStressScenario(
            name: "one-voice",
            referenceText: "",
            turns: [TaktStressTurn(voiceKey: "a", text: "", start: 0, end: 1.1)],
            expectedSounds: [.voice],
            samples: samples
        )
    }

    static func twoVoices() -> TaktStressScenario {
        let first = speechLike(frequency: 140, seconds: 0.9, amplitude: 0.22)
        let gap = [Float](repeating: 0, count: Int(sampleRate * 0.25))
        let second = speechLike(frequency: 260, seconds: 0.9, amplitude: 0.22)
        return TaktStressScenario(
            name: "two-voices",
            referenceText: "",
            turns: [
                TaktStressTurn(voiceKey: "a", text: "", start: 0, end: 0.9),
                TaktStressTurn(voiceKey: "b", text: "", start: 1.15, end: 2.05)
            ],
            expectedSounds: [.voice],
            samples: first + gap + second
        )
    }

    static func returningVoice() -> TaktStressScenario {
        let first = speechLike(frequency: 150, seconds: 0.8, amplitude: 0.22)
        let gap = [Float](repeating: 0, count: Int(sampleRate * 0.3))
        let other = speechLike(frequency: 255, seconds: 0.8, amplitude: 0.22)
        let again = speechLike(frequency: 152, seconds: 0.8, amplitude: 0.2)
        return TaktStressScenario(
            name: "returning-voice",
            referenceText: "",
            turns: [
                TaktStressTurn(voiceKey: "a", text: "", start: 0, end: 0.8),
                TaktStressTurn(voiceKey: "b", text: "", start: 1.1, end: 1.9),
                TaktStressTurn(voiceKey: "a", text: "", start: 2.2, end: 3.0)
            ],
            expectedSounds: [.voice],
            samples: first + gap + other + gap + again
        )
    }

    static func overlap() -> TaktStressScenario {
        let first = speechLike(frequency: 145, seconds: 1.2, amplitude: 0.2)
        var second = [Float](repeating: 0, count: Int(sampleRate * 0.5))
        second.append(contentsOf: speechLike(frequency: 250, seconds: 1.2, amplitude: 0.2))
        return TaktStressScenario(
            name: "overlap",
            referenceText: "",
            turns: [
                TaktStressTurn(voiceKey: "a", text: "", start: 0, end: 1.2),
                TaktStressTurn(voiceKey: "b", text: "", start: 0.5, end: 1.7)
            ],
            expectedSounds: [.voice],
            samples: mix(first, second)
        )
    }

    static func musicBed() -> TaktStressScenario {
        TaktStressScenario(
            name: "music",
            referenceText: "",
            turns: [],
            expectedSounds: [.music],
            samples: tone(frequency: 220, seconds: 1.2, amplitude: 0.18)
        )
    }

    static func coughBurst() -> TaktStressScenario {
        var samples = [Float](repeating: 0, count: Int(sampleRate * 1.0))
        var seed: UInt64 = 99
        let start = Int(sampleRate * 0.25)
        let end = Int(sampleRate * 0.42)
        for index in start..<end {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[index] = Float(Int(seed % 2_000) - 1_000) / 1_000 * 0.5
        }
        return TaktStressScenario(
            name: "cough",
            referenceText: "",
            turns: [],
            expectedSounds: [.cough],
            samples: samples
        )
    }

    static func screamBurst() -> TaktStressScenario {
        TaktStressScenario(
            name: "scream",
            referenceText: "",
            turns: [],
            expectedSounds: [.scream],
            samples: tone(frequency: 520, seconds: 0.7, amplitude: 0.36)
        )
    }

    static func laughterBursts() -> TaktStressScenario {
        let count = Int(sampleRate * 1.2)
        let samples = (0..<count).map { index -> Float in
            let t = Double(index) / sampleRate
            let burst = max(0, sin(2 * Double.pi * 6 * t))
            let carrier = sin(2 * Double.pi * 280 * t)
            return Float(burst * carrier) * 0.28
        }
        return TaktStressScenario(
            name: "laughter",
            referenceText: "",
            turns: [],
            expectedSounds: [.laughter],
            samples: samples
        )
    }

    static func noisyVoice() -> TaktStressScenario {
        var samples = speechLike(frequency: 170, seconds: 1.1, amplitude: 0.22)
        var seed: UInt64 = 7
        for index in samples.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[index] += Float(Int(seed % 200) - 100) / 100 * 0.03
        }
        return TaktStressScenario(
            name: "noisy-voice",
            referenceText: "",
            turns: [TaktStressTurn(voiceKey: "a", text: "", start: 0, end: 1.1)],
            expectedSounds: [.voice],
            samples: samples
        )
    }

    static func speechLike(frequency: Double, seconds: Double, amplitude: Float) -> [Float] {
        let count = Int(sampleRate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / sampleRate
            let syllable = 0.55 + 0.45 * sin(2 * Double.pi * 4 * t)
            return amplitude * Float(syllable) * Float(sin(2 * Double.pi * frequency * t))
        }
    }

    static func tone(frequency: Double, seconds: Double, amplitude: Float) -> [Float] {
        let count = Int(sampleRate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / sampleRate
            return amplitude * Float(sin(2 * Double.pi * frequency * t))
        }
    }

    static func mix(_ left: [Float], _ right: [Float]) -> [Float] {
        let count = max(left.count, right.count)
        return (0..<count).map { index in
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            return max(-1, min(1, a + b))
        }
    }

    static func pad(_ samples: [Float], to count: Int) -> [Float] {
        if samples.count >= count { return samples }
        return samples + [Float](repeating: 0, count: count - samples.count)
    }

    private static func overlap(
        _ a0: TimeInterval,
        _ a1: TimeInterval,
        _ b0: TimeInterval,
        _ b1: TimeInterval
    ) -> TimeInterval {
        max(0, min(a1, b1) - max(a0, b0))
    }
}

private extension Array where Element == String {
    var uniqueCount: Int { Set(self).count }
}
