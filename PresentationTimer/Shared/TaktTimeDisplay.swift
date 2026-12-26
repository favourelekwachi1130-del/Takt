import Foundation

/// One clock face for every timer surface: live ring, mini bar, widgets, recap.
///
/// Countdown labels use ceiling seconds so a late 1 Hz sample cannot skip a
/// displayed second (`118.95` still reads `1:59`, not `1:58`). The ring uses the
/// same remaining value, so the bar and the digits describe one instant.
enum TaktTimeDisplay {
    /// Whole seconds still showing on a countdown. `0` only when remaining is gone.
    static func countdownSeconds(_ remaining: TimeInterval) -> Int {
        guard remaining > 0 else { return 0 }
        return Int(ceil(remaining - 1e-9))
    }

    static func clock(_ remaining: TimeInterval) -> String {
        clock(seconds: countdownSeconds(remaining))
    }

    static func clock(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    /// 0...1 elapsed fraction from the same remaining the label uses.
    static func progress(remaining: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        let elapsed = duration - max(0, remaining)
        return min(1, max(0, elapsed / duration))
    }

    /// Nearest whole second for planned, elapsed, and recap values.
    static func elapsedSeconds(_ elapsed: TimeInterval) -> Int {
        max(0, Int(elapsed.rounded()))
    }

    static func elapsedClock(_ elapsed: TimeInterval) -> String {
        clock(seconds: elapsedSeconds(elapsed))
    }

    /// Signed delta for rehearsal recap, using the same nearest-second rule.
    static func deltaClock(_ delta: TimeInterval) -> String {
        let sign = delta >= 0 ? "+" : "-"
        return sign + elapsedClock(abs(delta))
    }

    /// Closed range for a Live Activity / widget countdown that stops at zero.
    /// `Text(_, style: .timer)` keeps counting upward after `endDate`; this interval does not.
    static func countdownInterval(
        endDate: Date,
        durationSeconds: Int,
        remainingSeconds: Int
    ) -> ClosedRange<Date> {
        let span = TimeInterval(max(durationSeconds, remainingSeconds, 1))
        let start = endDate.addingTimeInterval(-span)
        return start...max(endDate, start)
    }

    /// Count-up range for a meeting Island clock. The upper bound is a shift-length
    /// cap so the face cannot run unbounded if a stop update is missed.
    /// The range always contains `now`, including a start that has not arrived yet.
    static func countUpInterval(
        startedAt: Date,
        limit: TimeInterval = 8 * 3600,
        now: Date = .now
    ) -> ClosedRange<Date> {
        let start = min(startedAt, now)
        let cappedEnd = startedAt.addingTimeInterval(max(limit, 1))
        let end = max(cappedEnd, now.addingTimeInterval(1), start.addingTimeInterval(1))
        return start...end
    }

    /// Remaining seconds the Island should show. Running talks follow the wall-clock
    /// end date so a missed push cannot freeze the face. Paused talks stay frozen.
    static func islandTalkRemainingSeconds(
        isPaused: Bool,
        remainingSeconds: Int,
        segmentEndDate: Date,
        now: Date
    ) -> Int {
        if isPaused { return max(0, remainingSeconds) }
        if remainingSeconds <= 0 || segmentEndDate <= now { return 0 }
        return countdownSeconds(segmentEndDate.timeIntervalSince(now))
    }

    /// Elapsed seconds the meeting Island should show from the recorded start.
    static func islandMeetingElapsedSeconds(startedAt: Date, now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(startedAt).rounded(.down)))
    }
}
