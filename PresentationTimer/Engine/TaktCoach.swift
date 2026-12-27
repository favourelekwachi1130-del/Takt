import Foundation

// MARK: - Rehearsal coach domain (pure, deterministic, off-main safe)
//
// The coach's senses and judgment, split from its mouth and ears:
//   TaktSpeechTranscriber (ears, Services) → TaktCoverageTracker (did you say the thing?)
//   → TaktCoachPolicy (is it worth interrupting?) → TaktCoachAnnouncing (mouth, Services).
//
// Coverage uses deterministic keyword matching today (cheap, 1 Hz-safe). Semantic
// retrieval lives in the dedicated `TaktRAGStore` — not here. The policy does not
// change when either the tracker or the embedder is upgraded. See docs/ARCHITECTURE.md.

/// One recognized-speech fragment from the transcriber. Partials arrive as the speaker
/// talks; `isFinal` marks the end of an utterance. `language` is a BCP-47 / ISO code
/// when the engine detected or carried one; `nil` means unknown, never a translation.
/// `audioOffset` and `audioEnd` are seconds from the start of the captured audio when
/// the engine knows the line bounds. Word times stay on the line; they do not split it.
struct TaktTranscriptChunk: Equatable, Sendable {
    var text: String
    var isFinal: Bool
    var language: String?
    /// Seconds from the start of the captured audio, when the engine knows them.
    var audioOffset: TimeInterval?
    /// End of the same audio span, when the engine knows it.
    var audioEnd: TimeInterval?
    /// Mean engine confidence in 0...1, when the engine reported one.
    var confidence: Double?

    init(
        text: String,
        isFinal: Bool,
        language: String? = nil,
        audioOffset: TimeInterval? = nil,
        audioEnd: TimeInterval? = nil,
        confidence: Double? = nil
    ) {
        self.text = text
        self.isFinal = isFinal
        self.language = TaktTranscriptLanguage.normalized(language)
        self.audioOffset = audioOffset
        if let audioEnd, let audioOffset {
            self.audioEnd = max(audioEnd, audioOffset)
        } else {
            self.audioEnd = audioEnd
        }
        if let confidence {
            self.confidence = min(max(confidence, 0), 1)
        } else {
            self.confidence = nil
        }
    }

    /// True when this line carries a real start and end from the engine.
    var hasAudioTimes: Bool {
        guard let audioOffset, let audioEnd else { return false }
        return audioEnd >= audioOffset
    }
}

/// How much of one slide's pitch has actually been said.
struct TaktSlideCoverage: Equatable, Sendable {
    var slideIndex: Int
    var coveredPoints: [Bool]
    var coveredFraction: Double
    /// The first talking point not yet covered — what a coach would nudge about.
    var firstUncoveredPoint: String?
    /// True after at least one non-empty transcript chunk landed on this slide.
    var heardSpeech: Bool
}

/// Tracks which talking points the rehearsal has covered, per slide. Monotone within a
/// run (once covered, a point stays covered) — keyword heuristics tolerate noise better
/// that way; a semantic tracker may choose to be non-monotone.
struct TaktCoverageTracker: Sendable {
    private let points: [[String]]
    private let salientTokens: [[Set<String>]]
    private var seenTokens: [Set<String>]
    private var heardSpeech: [Bool]

    init(deck: TaktPitchDeck) {
        points = deck.slides.map { $0.talkingPoints }
        salientTokens = deck.slides.map { slide in
            slide.talkingPoints.map { Self.salientTokens(of: $0) }
        }
        seenTokens = [Set<String>](repeating: [], count: deck.slides.count)
        heardSpeech = [Bool](repeating: false, count: deck.slides.count)
    }

    /// Ingests recognized speech attributed to `slideIndex` (the segment live when heard).
    mutating func ingest(transcript: String, slideIndex: Int) {
        guard seenTokens.indices.contains(slideIndex) else { return }
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        heardSpeech[slideIndex] = true
        seenTokens[slideIndex].formUnion(Self.tokens(of: trimmed))
    }

    func coverage(for slideIndex: Int) -> TaktSlideCoverage {
        guard points.indices.contains(slideIndex) else {
            return TaktSlideCoverage(
                slideIndex: slideIndex,
                coveredPoints: [],
                coveredFraction: 1,
                firstUncoveredPoint: nil,
                heardSpeech: false
            )
        }
        let seen = seenTokens[slideIndex]
        let covered: [Bool] = points[slideIndex].indices.map { pointIndex in
            let salient = salientTokens[slideIndex][pointIndex]
            guard !salient.isEmpty else { return heardSpeech[slideIndex] } // stopword-only points need speech
            return Self.covers(salient: salient, seen: seen)
        }
        let coveredCount = covered.filter { $0 }.count
        let fraction = covered.isEmpty ? (heardSpeech[slideIndex] ? 1 : 0) : Double(coveredCount) / Double(covered.count)
        let firstUncovered = covered.firstIndex(of: false).map { points[slideIndex][$0] }
        return TaktSlideCoverage(
            slideIndex: slideIndex,
            coveredPoints: covered,
            coveredFraction: fraction,
            firstUncoveredPoint: firstUncovered,
            heardSpeech: heardSpeech[slideIndex]
        )
    }

    /// One- and two-token points need every token. Longer points need two-thirds.
    static func covers(salient: Set<String>, seen: Set<String>) -> Bool {
        let needed: Int
        if salient.count <= 2 {
            needed = salient.count
        } else {
            needed = max(2, Int((Double(salient.count) * 2.0 / 3.0).rounded(.up)))
        }
        let matched = salient.filter { matches($0, in: seen) }.count
        return matched >= needed
    }

    // MARK: - Tokens

    static func tokens(of text: String) -> Set<String> {
        TaktTextTokens.uniqueTokens(of: text)
    }

    static func salientTokens(of point: String) -> Set<String> {
        TaktTextTokens.uniqueTokens(of: point)
    }

    static func matches(_ needle: String, in haystack: Set<String>) -> Bool {
        TaktTextTokens.matches(needle, in: haystack)
    }
}

// MARK: - Policy (when is an interruption worth it?)

/// A coach that interrupts constantly gets fired. The budget knobs live here.
struct TaktCoachConfiguration: Equatable, Sendable {
    /// Never interrupt the first seconds of a slide — let the speaker settle.
    var graceSeconds: TimeInterval = 5
    /// Minimum gap between interventions (engine-relative seconds).
    var cooldownSeconds: TimeInterval = 20
    /// Final window of a slide where wrap-up logic applies.
    var wrapUpWindowSeconds: TimeInterval = 10
    /// "Behind": this much of the slide's time used…
    var behindTimeFraction: Double = 0.6
    /// …with less than this much of its content covered.
    var behindCoverageFraction: Double = 0.4
    /// "Ahead": content done with this much time still in hand.
    var aheadTimeFraction: Double = 0.35
    var aheadCoverageFraction: Double = 0.95
}

/// What the coach may say. Sparse by design — see `TaktCoachPolicy`.
enum TaktCoachIntervention: Equatable, Sendable {
    /// Past the time threshold with most content unsaid.
    case paceBehind(coveredFraction: Double, uncoveredPoint: String?)
    /// Slide is ending and a specific point never landed.
    case missedPoint(String)
    /// Everything covered and the slide is ending — exit cleanly.
    case wrapUp
    /// All content said very early — coach depth over speed.
    case paceAhead
}

/// Policy inputs — engine-relative timing plus coverage. Pure in, pure out.
struct TaktCoachInput: Equatable, Sendable {
    var segmentElapsed: TimeInterval
    var segmentDuration: TimeInterval
    var coverage: TaktSlideCoverage
    /// Engine-relative elapsed of the previous intervention on any slide (for cooldown).
    var elapsedAtLastIntervention: TimeInterval?
}

enum TaktCoachPolicy {
    static func evaluate(
        _ input: TaktCoachInput,
        configuration config: TaktCoachConfiguration = .init()
    ) -> TaktCoachIntervention? {
        let duration = input.segmentDuration
        guard duration > 0 else { return nil }
        let elapsed = input.segmentElapsed

        guard elapsed >= config.graceSeconds else { return nil }
        if let last = input.elapsedAtLastIntervention, elapsed - last < config.cooldownSeconds {
            return nil
        }

        let remaining = duration - elapsed
        let fraction = input.coverage.coveredFraction

        if remaining <= config.wrapUpWindowSeconds {
            if fraction < 0.999, let point = input.coverage.firstUncoveredPoint {
                return .missedPoint(point)
            }
            // Wrap-up is a claim that the points landed. Silence is not coverage.
            if fraction >= 0.999, input.coverage.heardSpeech {
                return .wrapUp
            }
            return nil
        }

        let timeFraction = elapsed / duration
        if timeFraction >= config.behindTimeFraction, fraction < config.behindCoverageFraction {
            return .paceBehind(coveredFraction: fraction, uncoveredPoint: input.coverage.firstUncoveredPoint)
        }
        if timeFraction <= config.aheadTimeFraction,
           fraction >= config.aheadCoverageFraction,
           input.coverage.heardSpeech {
            return .paceAhead
        }
        return nil
    }
}

/// Spoken phrasing for interventions (pure — the announcer only performs them).
enum TaktCoachPhrases {
    static func phrase(for intervention: TaktCoachIntervention) -> String {
        switch intervention {
        case .paceBehind(_, let uncoveredPoint):
            if let uncoveredPoint, !uncoveredPoint.isEmpty {
                return "Time check — most of this slide's time is gone. Land this next: \(uncoveredPoint)"
            }
            return "Time check — most of this slide's time is gone and key points are still unsaid. Pick up the pace."
        case .missedPoint(let point):
            return "Before you move on, land this: \(point)"
        case .wrapUp:
            return "All points covered. Wrap up cleanly and move on."
        case .paceAhead:
            return "You're ahead of the clock. Slow down — give the proof, not just the headline."
        }
    }
}
