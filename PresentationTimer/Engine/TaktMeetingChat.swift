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
        partialSpeakerIndex: Int? = nil,
        now: Date = Date()
    ) -> [TaktChatCluster] {
        var bubbles: [TaktChatBubble] = []
        let grouped = Dictionary(grouping: lines.filter(\.isFinal), by: \.turnIndex)
        for turn in grouped.keys.sorted() {
            let turnLines = (grouped[turn] ?? []).sorted { $0.spokenAt < $1.spokenAt }
            var run: [TaktTranscriptLine] = []
            func flush() {
                guard let first = run.first else { return }
                let speakerIndex = first.overlap ? 0 : (first.speakerIndex ?? 1)
                bubbles.append(
                    TaktChatBubble(
                        id: first.id,
                        turnIndex: turn,
                        speakerIndex: speakerIndex,
                        speakerLabel: first.overlap ? "Overlap" : TaktSpeakerTurns.displayName(for: first),
                        lines: run,
                        isPartial: false
                    )
                )
                run = []
            }
            for line in turnLines {
                if let first = run.first,
                   first.speakerIndex != line.speakerIndex || first.overlap != line.overlap {
                    flush()
                }
                run.append(line)
            }
            flush()
        }

        let partial = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            let last = bubbles.last
            let speakerIndex = partialSpeakerIndex ?? last?.speakerIndex ?? 1
            let turn = (last?.turnIndex ?? -1) + 1
            let typed = lines.last(where: { $0.speakerIndex == speakerIndex })?.speakerLabel
            let line = TaktTranscriptLine(
                spokenAt: now,
                text: partial,
                isFinal: false,
                language: partialLanguage,
                speakerLabel: typed,
                speakerIndex: speakerIndex,
                turnIndex: turn
            )
            bubbles.append(
                TaktChatBubble(
                    id: line.id,
                    turnIndex: turn,
                    speakerIndex: speakerIndex,
                    speakerLabel: TaktSpeakerTurns.displayName(
                        speakerLabel: typed,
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

    /// True when at least one speaker has a name the user typed.
    static func hasTypedNames(in lines: [TaktTranscriptLine]) -> Bool {
        lines.contains { line in
            let typed = line.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !typed.isEmpty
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

/// Live and recap transcript chrome. Session memory keeps the last choice.
struct TaktTranscriptDisplay: Equatable, Sendable {
    var showsTimestamps: Bool
    var showsSpeakerLabels: Bool
    var prefersTypedNames: Bool
    var showsLanguageTags: Bool
    var collapsesClusters: Bool

    static let `default` = TaktTranscriptDisplay(
        showsTimestamps: true,
        showsSpeakerLabels: true,
        prefersTypedNames: true,
        showsLanguageTags: true,
        collapsesClusters: false
    )

    func speakerLabel(displayName: String, speakerIndex: Int) -> String {
        if prefersTypedNames { return displayName }
        return "Speaker \(max(speakerIndex, 1))"
    }

    func shouldShowLanguageTags(mixedLanguages: Bool) -> Bool {
        showsLanguageTags && mixedLanguages
    }

    func visibleBubbles(_ bubbles: [TaktChatBubble], collapsed: Bool) -> [TaktChatBubble] {
        guard collapsed, bubbles.count > 1 else { return bubbles }
        return Array(bubbles.suffix(1))
    }

    func hiddenBubbleCount(_ bubbles: [TaktChatBubble], collapsed: Bool) -> Int {
        max(0, bubbles.count - visibleBubbles(bubbles, collapsed: collapsed).count)
    }

    mutating func toggleTimestamps() { showsTimestamps.toggle() }
    mutating func toggleSpeakerLabels() { showsSpeakerLabels.toggle() }
    mutating func toggleNameStyle() { prefersTypedNames.toggle() }
    mutating func toggleLanguageTags() { showsLanguageTags.toggle() }
    mutating func toggleCollapsedClusters() { collapsesClusters.toggle() }
}

/// Last transcript chrome for this app session. Not persisted across launches.
enum TaktTranscriptDisplaySession {
    static var current = TaktTranscriptDisplay.default
    static var tapTimeUsed = false
    static var copyUsed = false
    static var nameSpeakerUsed = false

    static func reset() {
        current = .default
        tapTimeUsed = false
        copyUsed = false
        nameSpeakerUsed = false
    }
}
