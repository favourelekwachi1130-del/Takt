import Foundation

/// Builds a coach deck from a saved plan. Talking points win; otherwise the speaker
/// note and title become the coverage targets so a hand-built plan can still be coached.
enum TaktCoachDeckBuilder {
    static func deck(from preset: Preset) -> TaktPitchDeck {
        let slides: [TaktSlidePitch] = preset.segments.enumerated().map { index, segment in
            let points = coveragePoints(for: segment)
            return TaktSlidePitch(
                index: index,
                title: segment.title,
                role: TaktSlideRole.role(for: index, count: preset.segments.count),
                hook: segment.speakerNote,
                talkingPoints: points,
                transition: ""
            )
        }
        let allocations = preset.segments.enumerated().map { index, segment in
            TaktPitchSlideAllocation(
                index: index,
                title: segment.title,
                seconds: max(1, Int(segment.durationSeconds.rounded())),
                shareOfTalk: 0
            )
        }
        let total = allocations.reduce(0) { $0 + $1.seconds }
        let count = max(allocations.count, 1)
        let plan = TaktPitchPacingPlan(
            allocations: allocations.map {
                TaktPitchSlideAllocation(
                    index: $0.index,
                    title: $0.title,
                    seconds: $0.seconds,
                    shareOfTalk: total == 0 ? 0 : Double($0.seconds) / Double(total)
                )
            },
            totalSeconds: TimeInterval(total),
            averageSecondsPerSlide: Double(total) / Double(count)
        )
        return TaktPitchDeck(slides: slides, pacing: plan)
    }

    static func coveragePoints(for segment: Segment) -> [String] {
        let stored = segment.talkingPoints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !stored.isEmpty { return stored }
        let note = spokenNote(segment.speakerNote)
        if !note.isEmpty { return [note] }
        let title = segment.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? [] : [title]
    }

    /// Pitch presets store "Target ~M:SS — hook". Coverage should track the spoken hook,
    /// not the clock label the speaker will never recite.
    static func spokenNote(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("target ~") else { return trimmed }
        if let range = trimmed.range(of: " — ") {
            let spoken = trimmed[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            return spoken.isEmpty ? trimmed : spoken
        }
        return trimmed
    }
}
