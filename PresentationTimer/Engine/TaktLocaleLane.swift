import Foundation

/// One locale's transcription of the same audio. Confidence decides the lane.
/// Returned text alone is not enough for a wrong-language lane to win.
struct TaktLocaleLaneResult: Equatable, Sendable {
    var localeIdentifier: String
    var text: String
    var meanConfidence: Double?
}

enum TaktLocaleLane {
    /// Below this, a lane with words is treated as a guess, not a winner.
    static let minimumConfidence = 0.45

    /// Picks one lane. A lane with text but weak confidence loses to a stronger
    /// lane. Empty text never wins. Unknown confidence can win only when no
    /// scored lane cleared the bar.
    static func winner(from lanes: [TaktLocaleLaneResult]) -> TaktLocaleLaneResult? {
        let spoken = lanes.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !spoken.isEmpty else { return nil }

        let scored = spoken.filter { ($0.meanConfidence ?? -1) >= minimumConfidence }
        if let best = scored.max(by: { ($0.meanConfidence ?? 0) < ($1.meanConfidence ?? 0) }) {
            return best
        }

        let unscored = spoken.filter { $0.meanConfidence == nil }
        if scored.isEmpty, unscored.count == 1, spoken.count == 1 {
            return unscored[0]
        }
        return nil
    }

    /// True when this lane must be rejected even though it returned words.
    static func rejects(_ lane: TaktLocaleLaneResult, against others: [TaktLocaleLaneResult]) -> Bool {
        winner(from: others + [lane])?.localeIdentifier != lane.localeIdentifier
            || (lane.meanConfidence ?? 1) < minimumConfidence && others.contains {
                ($0.meanConfidence ?? -1) >= minimumConfidence
                    && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
    }
}
