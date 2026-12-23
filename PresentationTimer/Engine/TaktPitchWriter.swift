import Foundation

// MARK: - Pitch writing domain (the agent's second half: words, not just numbers)
//
// `TaktPitchPacingEngine` decides *how long* each slide gets; a `TaktPitchWriterEngine`
// decides *what to say* — a hook, talking points, and a transition per slide. Together
// they close the rehearsal loop: slides in → pitch deck + pacing out → timed rehearsal
// (the hook appears as the live speaker note) → recap against the plan.
//
// The shipping implementation (`TaktTemplatePitchWriter`) is deterministic and on-device.
// The neural engine (Core ML / Foundation Models) conforms to the same protocol and swaps
// in at one call site — see docs/ARCHITECTURE.md.

/// How the talk should sound; steers template phrasing and, later, model prompting.
enum TaktPitchTone: String, CaseIterable, Sendable {
    case keynote
    case investor
    case lecture
    case celebration

    var displayName: String {
        switch self {
        case .keynote: return "Keynote"
        case .investor: return "Investor pitch"
        case .lecture: return "Lecture"
        case .celebration: return "Celebration"
        }
    }
}

/// A slide's job in the arc of the talk. Drives both writing and default emphasis.
enum TaktSlideRole: String, Sendable {
    case opening
    case core
    case closing

    static func role(for index: Int, count: Int) -> TaktSlideRole {
        if count > 1, index == count - 1 { return .closing }
        if index == 0 { return .opening }
        return .core
    }

    /// Default emphasis applied when the caller left emphasis untouched (1.0):
    /// closings land the ask and run long; openings stay tight.
    var defaultEmphasis: Double {
        switch self {
        case .opening: return 0.9
        case .core: return 1.0
        case .closing: return 1.15
        }
    }
}

/// Everything the writer needs: the deck plus the framing of the talk.
struct TaktPitchBrief: Equatable, Sendable {
    var topic: String
    var audience: String
    var slides: [TaktPitchSlide]
    var totalSeconds: TimeInterval
    var tone: TaktPitchTone
    var minimumSecondsPerSlide: TimeInterval

    init(
        topic: String = "",
        audience: String = "",
        slides: [TaktPitchSlide],
        totalSeconds: TimeInterval,
        tone: TaktPitchTone = .keynote,
        minimumSecondsPerSlide: TimeInterval = 15
    ) {
        self.topic = topic
        self.audience = audience
        self.slides = slides
        self.totalSeconds = totalSeconds
        self.tone = tone
        self.minimumSecondsPerSlide = minimumSecondsPerSlide
    }

    init(
        topic: String = "",
        audience: String = "",
        slideCount: Int,
        totalSeconds: TimeInterval,
        tone: TaktPitchTone = .keynote,
        minimumSecondsPerSlide: TimeInterval = 15
    ) {
        self.init(
            topic: topic,
            audience: audience,
            slides: (0..<max(0, slideCount)).map { TaktPitchSlide(index: $0, title: "Slide \($0 + 1)") },
            totalSeconds: totalSeconds,
            tone: tone,
            minimumSecondsPerSlide: minimumSecondsPerSlide
        )
    }
}

/// The written pitch for one slide.
struct TaktSlidePitch: Equatable, Sendable {
    var index: Int
    var title: String
    var role: TaktSlideRole
    /// One-line cue shown on the live timer as the speaker note.
    var hook: String
    /// 2–4 bullets to hit, in order (a 4th appears when the slide's visible text is known).
    var talkingPoints: [String]
    /// Line that hands off to the next slide (empty on the last slide).
    var transition: String
}

/// Words + numbers for a whole deck.
struct TaktPitchDeck: Equatable, Sendable {
    var slides: [TaktSlidePitch]
    var pacing: TaktPitchPacingPlan

    var averageSecondsPerSlide: TimeInterval { pacing.averageSecondsPerSlide }
}

/// Writes per-slide pitch content. Implementations must be deterministic for identical
/// briefs and safe to call off the main actor (neural engines: run inference off-main).
protocol TaktPitchWriterEngine: Sendable {
    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch]
}

enum TaktPitchComposeError: Error, Equatable {
    /// The writer returned pitches that don't line up 1:1 with the brief's slides.
    case slideCoverageMismatch
}

/// On-device, deterministic writer (shipping default). Structured rhetorical templates
/// keyed by slide role and tone — deliberately plain so the neural upgrade only has to
/// beat "useful and specific," not "fancy."
struct TaktTemplatePitchWriter: TaktPitchWriterEngine {
    init() {}

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        let count = brief.slides.count
        return brief.slides.map { slide in
            let role = TaktSlideRole.role(for: slide.index, count: count)
            let isLast = slide.index == count - 1
            return TaktSlidePitch(
                index: slide.index,
                title: slide.title,
                role: role,
                hook: hook(for: role, brief: brief, slide: slide),
                talkingPoints: talkingPoints(for: role, brief: brief, slide: slide),
                transition: isLast ? "" : transition(for: role, brief: brief)
            )
        }
    }

    private func framing(_ brief: TaktPitchBrief) -> (topic: String, audience: String) {
        (
            brief.topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "your topic" : brief.topic,
            brief.audience.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "the room" : brief.audience
        )
    }

    private func hook(for role: TaktSlideRole, brief: TaktPitchBrief, slide: TaktPitchSlide) -> String {
        let (topic, audience) = framing(brief)
        switch (role, brief.tone) {
        case (.opening, .keynote): return "Open on the stakes: why \(topic) matters to \(audience) right now."
        case (.opening, .investor): return "Lead with the problem and the size of the prize."
        case (.opening, .lecture): return "Frame the question today answers, and why it’s worth \(audience)’s time."
        case (.opening, .celebration): return "Open warm: one specific moment that captures why we’re here."
        case (.core, _): return "One idea per slide — \(slide.title): claim, proof, then move."
        case (.closing, .keynote): return "Land it: the one thing \(audience) should repeat tomorrow."
        case (.closing, .investor): return "The ask, exact: round size, use of funds, the milestone it buys."
        case (.closing, .lecture): return "Close the loop: answer the opening question in one sentence."
        case (.closing, .celebration): return "Toast the people, name the next chapter, end on a high note."
        }
    }

    private func talkingPoints(for role: TaktSlideRole, brief: TaktPitchBrief, slide: TaktPitchSlide) -> [String] {
        let (topic, audience) = framing(brief)
        switch role {
        case .opening:
            return [
                "Hook: a number, story, or question about \(topic) that earns the next minute.",
                "Promise: what \(audience) walks away with.",
                "Roadmap in one breath — no details yet."
            ]
        case .core:
            var points = [
                "Claim: the single point of “\(slide.title)” in one sentence.",
                "Proof: the strongest evidence or example you have — specifics over adjectives.",
                "So-what: tie it back to \(audience) before advancing."
            ]
            // Vision upstream (OCR of the slide render): when the slide's text is known,
            // coach the speaker to add value beyond reading it aloud.
            if !slide.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                points.append("Call out the slide's key line — don't read it verbatim.")
            }
            return points
        case .closing:
            return [
                "Recap the arc in three beats — problem, turn, payoff.",
                "The ask or takeaway, stated once, plainly.",
                "Stop talking. Let the last line land."
            ]
        }
    }

    private func transition(for role: TaktSlideRole, brief: TaktPitchBrief) -> String {
        switch role {
        case .opening: return "Bridge: “So where do we start? With what’s broken.”"
        case .core: return "Bridge: “Which raises the obvious next question…”"
        case .closing: return ""
        }
    }
}

/// Combines a pacing engine and a writer engine into a single deck: slides in,
/// rehearse-ready pitch out. This is the one call site the neural upgrade replaces
/// (or reuses — a neural writer can still delegate timing to the heuristic pacer).
struct TaktPitchDeckComposer: Sendable {
    var pacingEngine: any TaktPitchPacingEngine
    var writer: any TaktPitchWriterEngine

    init(
        pacingEngine: any TaktPitchPacingEngine = TaktHeuristicPitchPacingEngine(),
        writer: any TaktPitchWriterEngine = TaktTemplatePitchWriter()
    ) {
        self.pacingEngine = pacingEngine
        self.writer = writer
    }

    func composeDeck(for brief: TaktPitchBrief) async throws -> TaktPitchDeck {
        // Roles set default emphasis (closings run long, openings stay tight) unless the
        // caller pinned an explicit emphasis on the slide.
        let count = brief.slides.count
        let pacedSlides = brief.slides.map { slide -> TaktPitchSlide in
            guard slide.emphasis == 1 else { return slide }
            var s = slide
            s.emphasis = TaktSlideRole.role(for: slide.index, count: count).defaultEmphasis
            return s
        }
        let pacingRequest = TaktPitchPacingRequest(
            slides: pacedSlides,
            totalSeconds: brief.totalSeconds,
            minimumSecondsPerSlide: brief.minimumSecondsPerSlide
        )

        async let pacing = pacingEngine.pacingPlan(for: pacingRequest)
        async let pitches = writer.writePitch(for: brief)
        let (plan, written) = try await (pacing, pitches)

        guard written.count == count, zip(written, brief.slides).allSatisfy({ $0.0.index == $0.1.index }) else {
            throw TaktPitchComposeError.slideCoverageMismatch
        }
        return TaktPitchDeck(slides: written, pacing: plan)
    }
}

extension Preset {
    /// Builds a runnable preset from a composed pitch deck: one segment per slide, paced
    /// by the plan. The speaker note pairs the slide's time target with its hook, so
    /// pacing and content travel together onto the live timer.
    init(pitchDeck deck: TaktPitchDeck, name: String) {
        self.init(
            name: name,
            segments: zip(deck.slides, deck.pacing.allocations).map { pitch, allocation in
                Segment(
                    title: pitch.title.isEmpty ? "Slide \(pitch.index + 1)" : pitch.title,
                    durationSeconds: TimeInterval(allocation.seconds),
                    speakerNote: "Target ~\(taktPitchTimeString(allocation.seconds)) — \(pitch.hook)",
                    talkingPoints: pitch.talkingPoints
                )
            }
        )
    }
}

private func taktPitchTimeString(_ seconds: Int) -> String {
    String(format: "%d:%02d", seconds / 60, seconds % 60)
}
