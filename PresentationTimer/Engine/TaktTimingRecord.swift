import Foundation

/// One frozen timing sample. Every surface that shows or schedules time reads this
/// record — never a fresh `Date()` mixed with a stale elapsed value.
struct TaktTimingRecord: Equatable, Sendable {
    var sampledAt: Date
    var runState: TimerRunState
    var segmentIndex: Int
    var segmentCount: Int
    var segmentTitle: String
    var segmentDuration: TimeInterval
    var elapsedInSegment: TimeInterval
    var remainingInSegment: TimeInterval
    var remainingInTalk: TimeInterval
    var plannedTalkDuration: TimeInterval
    var sessionWallElapsed: TimeInterval?
    /// Wall-clock instant the current segment ends. `nil` unless the run is active.
    var segmentEndDate: Date?
    var talkEndDate: Date?
    var displaySegmentSeconds: Int
    var displayTalkSeconds: Int
    var progressInSegment: Double
    var progressInTalk: Double
    var completedSegmentActualElapsed: [TimeInterval]

    var segmentClock: String { TaktTimeDisplay.clock(seconds: displaySegmentSeconds) }
    var talkClock: String { TaktTimeDisplay.clock(seconds: displayTalkSeconds) }
}

/// Recap analysis rooted in the same planned vs actual seconds the summary already shows.
enum TaktTalkRecap {
    struct SegmentTiming: Equatable, Sendable {
        var title: String
        var plannedSeconds: TimeInterval
        var actualSeconds: TimeInterval

        var deltaSeconds: TimeInterval { actualSeconds - plannedSeconds }
    }

    static func paceLine(
        plannedTotal: TimeInterval,
        wallSeconds: TimeInterval?,
        segments: [SegmentTiming]
    ) -> String {
        let planned = TaktTimeDisplay.elapsedClock(plannedTotal)
        guard let wallSeconds else {
            return "Planned \(planned)"
        }
        let delta = wallSeconds - plannedTotal
        var line = "\(deltaLabel(delta)) · planned \(planned)"
        if let worst = worstDrift(in: segments) {
            line += ". \(worst.title) ran \(deltaLabel(worst.deltaSeconds).lowercased())."
        }
        return line
    }

    static func worstDrift(in segments: [SegmentTiming]) -> SegmentTiming? {
        let drifted = segments.filter { TaktTimeDisplay.elapsedSeconds(abs($0.deltaSeconds)) >= 2 }
        return drifted.max { abs($0.deltaSeconds) < abs($1.deltaSeconds) }
    }

    static func deltaLabel(_ delta: TimeInterval) -> String {
        let absSec = TaktTimeDisplay.elapsedSeconds(abs(delta))
        if absSec < 2 {
            return "On plan"
        }
        let clock = TaktTimeDisplay.clock(seconds: absSec)
        return delta > 0 ? "\(clock) over" : "\(clock) under"
    }
}
