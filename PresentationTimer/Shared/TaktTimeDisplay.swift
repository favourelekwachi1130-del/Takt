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
}
