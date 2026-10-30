import Foundation

// MARK: - Pitch pacing domain (pure, deterministic, off-main safe)
//
// Architecture seam for the upcoming **neural pitch engine**: given slides, produce a
// per-slide pacing plan — how long to spend on each slide, and the talk's average
// seconds-per-slide. The heuristic engine below ships today and runs fully on-device;
// a Core ML / Apple Neural Engine implementation conforms to the same
// `TaktPitchPacingEngine` protocol and swaps in at one call site (docs/ARCHITECTURE.md).

/// One slide to pace. `emphasis` scales the slide's share of the talk (1 = average);
/// content-aware engines can raise it for dense slides and lower it for title/outro slides.
struct TaktPitchSlide: Equatable, Hashable, Sendable {
    var index: Int
    var title: String
    /// Visible slide text (from OCR / vision upstream). The pitch agent reads this to write
    /// per-slide content; empty when only a count or title is known.
    var text: String
    var emphasis: Double

    init(index: Int, title: String = "", text: String = "", emphasis: Double = 1) {
        self.index = index
        self.title = title
        self.text = text
        self.emphasis = min(2, max(0.5, emphasis))
    }
}

/// What the engine is asked to pace.
struct TaktPitchPacingRequest: Equatable, Sendable {
    var slides: [TaktPitchSlide]
    /// Target talk length in seconds (whole seconds are allocated; see plan rounding).
    var totalSeconds: TimeInterval
    /// No slide may be paced below this floor (default 15 s).
    var minimumSecondsPerSlide: TimeInterval

    init(
        slides: [TaktPitchSlide],
        totalSeconds: TimeInterval,
        minimumSecondsPerSlide: TimeInterval = 15
    ) {
        self.slides = slides
        self.totalSeconds = totalSeconds
        self.minimumSecondsPerSlide = minimumSecondsPerSlide
    }

    /// Convenience: a deck of `count` untitled slides.
    init(
        slideCount: Int,
        totalSeconds: TimeInterval,
        minimumSecondsPerSlide: TimeInterval = 15
    ) {
        self.init(
            slides: (0..<max(0, slideCount)).map { TaktPitchSlide(index: $0, title: "Slide \($0 + 1)") },
            totalSeconds: totalSeconds,
            minimumSecondsPerSlide: minimumSecondsPerSlide
        )
    }
}

/// Paced time for one slide.
struct TaktPitchSlideAllocation: Equatable, Hashable, Sendable {
    var index: Int
    var title: String
    /// Whole seconds to spend on this slide.
    var seconds: Int
    /// Fraction of the total talk (0...1).
    var shareOfTalk: Double
}

/// The full pacing plan: per-slide times plus the talk average the speaker should aim for.
struct TaktPitchPacingPlan: Equatable, Sendable {
    var allocations: [TaktPitchSlideAllocation]
    var totalSeconds: TimeInterval
    /// `totalSeconds / slideCount` — the average time per slide to rehearse against.
    var averageSecondsPerSlide: TimeInterval
}

enum TaktPitchPacingError: Error, Equatable {
    case noSlides
    case nonPositiveTotal
    /// `minimumSecondsPerSlide × slideCount > totalSeconds` — cannot honor the floor.
    case infeasibleMinimum
}

/// Builds per-slide pacing plans from slide inputs. Implementations must be deterministic
/// for identical requests and safe to call off the main actor.
protocol TaktPitchPacingEngine: Sendable {
    func pacingPlan(for request: TaktPitchPacingRequest) async throws -> TaktPitchPacingPlan
}

/// On-device heuristic engine (shipping default): position-weighted distribution with a
/// per-slide floor, resolved by water-filling and largest-remainder rounding so
/// allocations always sum to the talk total. O(n) time, no I/O, fully deterministic.
struct TaktHeuristicPitchPacingEngine: TaktPitchPacingEngine {
    init() {}

    func pacingPlan(for request: TaktPitchPacingRequest) async throws -> TaktPitchPacingPlan {
        let slides = request.slides
        guard !slides.isEmpty else { throw TaktPitchPacingError.noSlides }
        let total = request.totalSeconds
        guard total > 0 else { throw TaktPitchPacingError.nonPositiveTotal }
        let floor_ = max(1, request.minimumSecondsPerSlide)
        guard floor_ * Double(slides.count) <= total else { throw TaktPitchPacingError.infeasibleMinimum }

        let n = slides.count
        // Positional weight: title/outro slides run shorter, core slides run longer
        // (smooth sine bell, 0.8 at the edges → 1.2 at the center), scaled by emphasis.
        let weights: [Double] = slides.map { slide in
            let x = (Double(slide.index) + 0.5) / Double(n)
            let bell = sin(Double.pi * x)
            return (0.8 + 0.4 * bell) * slide.emphasis
        }

        let seconds = Self.waterfill(total: total, floor: floor_, weights: weights)
        let whole = Self.largestRemainder(seconds, targetSum: Int(total.rounded()))

        let allocations = zip(slides, whole).map { slide, sec in
            TaktPitchSlideAllocation(
                index: slide.index,
                title: slide.title,
                seconds: sec,
                shareOfTalk: total > 0 ? Double(sec) / total : 0
            )
        }
        return TaktPitchPacingPlan(
            allocations: allocations,
            totalSeconds: total,
            averageSecondsPerSlide: total / Double(n)
        )
    }

    /// Distributes `total` across weights, pinning any slide that would fall below
    /// `floor` and redistributing the remainder among the rest (bounded, converges).
    private static func waterfill(total: Double, floor: Double, weights: [Double]) -> [Double] {
        var result = [Double](repeating: 0, count: weights.count)
        var pinned = [Bool](repeating: false, count: weights.count)
        var remaining = total
        var activeWeight = weights.reduce(0, +)

        var changed = true
        while changed {
            changed = false
            for i in weights.indices where !pinned[i] {
                let share = activeWeight > 0 ? remaining * weights[i] / activeWeight : 0
                if share < floor {
                    pinned[i] = true
                    result[i] = floor
                    remaining -= floor
                    activeWeight -= weights[i]
                    changed = true
                }
            }
        }
        for i in weights.indices where !pinned[i] {
            result[i] = activeWeight > 0 ? remaining * weights[i] / activeWeight : 0
        }
        return result
    }

    /// Rounds to whole seconds while preserving the exact target sum:
    /// floor everything, then hand one second to the largest fractional remainders.
    private static func largestRemainder(_ values: [Double], targetSum: Int) -> [Int] {
        var whole = values.map { Int($0.rounded(.down)) }
        var remainder = targetSum - whole.reduce(0, +)
        let order = values.indices.sorted { lhs, rhs in
            let fl = values[lhs] - Double(whole[lhs])
            let fr = values[rhs] - Double(whole[rhs])
            return fl == fr ? lhs < rhs : fl > fr
        }
        var i = 0
        while remainder > 0, i < order.count {
            whole[order[i]] += 1
            remainder -= 1
            i += 1
        }
        return whole
    }
}

extension Preset {
    /// Builds a runnable preset from a pacing plan (one segment per slide).
    init(pacingPlan plan: TaktPitchPacingPlan, name: String) {
        self.init(
            name: name,
            segments: plan.allocations.map {
                Segment(
                    title: $0.title.isEmpty ? "Slide \($0.index + 1)" : $0.title,
                    durationSeconds: TimeInterval($0.seconds)
                )
            }
        )
    }
}
