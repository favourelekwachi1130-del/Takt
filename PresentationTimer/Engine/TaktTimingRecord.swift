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
