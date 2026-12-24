import Foundation

/// One Messages-style bubble. Interjections stay their own short bubbles.
struct TaktChatBubble: Equatable, Sendable, Identifiable {
    var id: UUID
    var turnIndex: Int
    var speakerIndex: Int
    var speakerLabel: String
    var lines: [TaktTranscriptLine]
    var isPartial: Bool

    var text: String {
        lines.map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var spokenAt: Date? { lines.first?.spokenAt }

    var language: String? {
        let codes = lines.compactMap { TaktTranscriptLanguage.normalized($0.language) }
        if codes.isEmpty { return nil }
        if Set(codes).count == 1 { return codes[0] }
        return codes.first
    }
}

/// Consecutive bubbles from the same speaker. A speaker change starts a new cluster.
struct TaktChatCluster: Equatable, Sendable, Identifiable {
    var id: Int
    var speakerIndex: Int
    var speakerLabel: String
    var bubbles: [TaktChatBubble]
    var alignTrailing: Bool
    var showsTimestamp: Bool
}

/// Pure grouping for the live and recap transcript. No names are invented.
enum TaktMeetingChat {
    static let timestampGap: TimeInterval = 120

    static func clusters(
        from lines: [TaktTranscriptLine],
        partialText: String = "",
        partialLanguage: String? = nil,
        now: Date = Date()
    ) -> [TaktChatCluster] {
        var bubbles: [TaktChatBubble] = []
        let grouped = Dictionary(grouping: lines.filter(\.isFinal), by: \.turnIndex)
        for turn in grouped.keys.sorted() {
            let turnLines = (grouped[turn] ?? []).sorted { $0.spokenAt < $1.spokenAt }
            guard let first = turnLines.first else { continue }
            let speakerIndex = first.speakerIndex ?? max(turn, 0) + 1
            bubbles.append(
                TaktChatBubble(
                    id: first.id,
                    turnIndex: turn,
                    speakerIndex: speakerIndex,
                    speakerLabel: TaktSpeakerTurns.displayName(for: first),
                    lines: turnLines,
                    isPartial: false
                )
            )
        }

        let partial = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            let last = bubbles.last
            let speakerIndex = last?.speakerIndex ?? 1
            let turn = (last?.turnIndex ?? -1) + 1
            let line = TaktTranscriptLine(
                spokenAt: now,
                text: partial,
                isFinal: false,
                language: partialLanguage,
                speakerIndex: speakerIndex,
                turnIndex: turn
            )
            bubbles.append(
                TaktChatBubble(
                    id: line.id,
                    turnIndex: turn,
                    speakerIndex: speakerIndex,
                    speakerLabel: last?.speakerLabel ?? TaktSpeakerTurns.displayName(
                        speakerLabel: nil,
                        speakerIndex: speakerIndex,
                        turnIndex: turn
                    ),
                    lines: [line],
                    isPartial: true
                )
            )
        }

        var clusters: [TaktChatCluster] = []
        var previousSpokenAt: Date?
        for bubble in bubbles {
            if var current = clusters.last, current.speakerIndex == bubble.speakerIndex {
                current.bubbles.append(bubble)
                current.speakerLabel = bubble.speakerLabel
                clusters[clusters.count - 1] = current
            } else {
                let spokenAt = bubble.spokenAt
                let gap = previousSpokenAt.flatMap { previous in
                    spokenAt.map { $0.timeIntervalSince(previous) }
                } ?? timestampGap
                clusters.append(
                    TaktChatCluster(
                        id: clusters.count,
                        speakerIndex: bubble.speakerIndex,
                        speakerLabel: bubble.speakerLabel,
                        bubbles: [bubble],
                        alignTrailing: bubble.speakerIndex % 2 == 0,
                        showsTimestamp: clusters.isEmpty || gap >= timestampGap
                    )
                )
            }
            previousSpokenAt = bubble.spokenAt ?? previousSpokenAt
        }
        return clusters
    }

    /// Types a name onto every line from that anonymous speaker. Empty clears the name.
    static func rename(
        speakerIndex: Int,
        to name: String,
        in lines: [TaktTranscriptLine]
    ) -> [TaktTranscriptLine] {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.map { line in
            var next = line
            if line.speakerIndex == speakerIndex {
                next.speakerLabel = label.isEmpty ? nil : label
            }
            return next
        }
    }

    /// After a CAF re-read, copy user-typed names back onto the same speaker index.
    static func restoreSpeakerLabels(
        from previous: [TaktTranscriptLine],
        onto lines: [TaktTranscriptLine]
    ) -> [TaktTranscriptLine] {
        var names: [Int: String] = [:]
        for line in previous {
            guard let index = line.speakerIndex else { continue }
            let typed = line.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !typed.isEmpty { names[index] = typed }
        }
        guard !names.isEmpty else { return lines }
        return lines.map { line in
            var next = line
            if next.speakerLabel == nil, let index = next.speakerIndex, let name = names[index] {
                next.speakerLabel = name
            }
            return next
        }
    }
}
