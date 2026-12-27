import Foundation

/// One anonymous "who spoke when" span. Engine IDs stay internal and are remapped
/// to Speaker 1, Speaker 2. Names never come from the audio.
struct TaktTimedSpeaker: Equatable, Sendable {
    /// Opaque cluster id from the on-device diarizer. Never shown as a person.
    var clusterID: String
    var start: TimeInterval
    var end: TimeInterval
}

enum TaktSpeakerSense: String, Codable, Sendable {
    /// Voice clustering ran on this iPhone. Labels are still anonymous.
    case diarization
    /// Diarization models were missing or failed. Turns follow pauses.
    case pause
}

/// Groups captured lines into group-chat turns. Interjections stay their own
/// short turns. The app never invents a person's name.
enum TaktSpeakerTurns {
    static let pauseThreshold: TimeInterval = 2.5

    /// Short replies that must stay in the transcript as their own turns.
    static let interjectionPhrases: Set<String> = [
        "wait", "wait up", "yes", "yeah", "yep", "yup", "no", "nope",
        "ok", "okay", "hold on", "hang on", "sorry", "right", "sure",
        "stop", "got it", "one sec", "one second", "uh huh", "mm hmm",
        "mm-hmm", "uh-huh", "excuse me", "pardon"
    ]

    static func isInterjection(_ text: String) -> Bool {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return false }
        if interjectionPhrases.contains(normalized) { return true }
        let words = normalized.split(separator: " ")
        return words.count <= 3 && interjectionPhrases.contains(normalized)
    }

    /// User-typed name wins. Otherwise an anonymous Speaker N label.
    static func displayName(
        speakerLabel: String?,
        speakerIndex: Int?,
        turnIndex: Int
    ) -> String {
        let typed = speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !typed.isEmpty { return typed }
        if let speakerIndex, speakerIndex > 0 {
            return "Speaker \(speakerIndex)"
        }
        return "Speaker 1"
    }

    static func displayName(for line: TaktTranscriptLine) -> String {
        let typed = line.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if typed.isEmpty, line.overlap {
            return "Overlap"
        }
        return displayName(
            speakerLabel: line.speakerLabel,
            speakerIndex: line.speakerIndex,
            turnIndex: line.turnIndex
        )
    }

    /// Remaps opaque cluster ids to 1-based anonymous indices in first-seen order.
    /// A cluster id that looks like a person's name is still only Speaker N.
    static func stableSpeakerIndex(from clusterID: String) -> Int? {
        guard clusterID.hasPrefix("speaker-"),
              let stable = Int(clusterID.dropFirst("speaker-".count)),
              stable > 0 else { return nil }
        return stable
    }

    static func anonymousIndex(for clusterID: String, map: inout [String: Int]) -> Int {
        if let existing = map[clusterID] { return existing }
        if let stable = stableSpeakerIndex(from: clusterID) {
            map[clusterID] = stable
            return stable
        }
        let next = (map.values.max() ?? 0) + 1
        map[clusterID] = next
        return next
    }

    static func clusterID(
        at time: TimeInterval,
        in segments: [TaktTimedSpeaker],
        slack: TimeInterval = 0.45
    ) -> String? {
        if isOverlap(at: time, in: segments, slack: slack) { return nil }
        let covering = segments.filter { time >= $0.start - slack && time <= $0.end + slack }
        // Prefer the shortest covering span so a brief interjection is not
        // swallowed by a longer overlapping turn.
        if let best = covering.min(by: { ($0.end - $0.start) < ($1.end - $1.start) }) {
            return best.clusterID
        }
        return nil
    }

    /// Two different voices covering the same moment. The line stays unlabeled.
    static func isOverlap(
        at time: TimeInterval,
        in segments: [TaktTimedSpeaker],
        slack: TimeInterval = 0.2
    ) -> Bool {
        let covering = segments.filter { time >= $0.start - slack && time <= $0.end + slack }
        return Set(covering.map(\.clusterID)).count > 1
    }

    /// Splits a timed line when the voice changes inside it. Words stay verbatim.
    static func split(
        _ line: TaktTranscriptLine,
        meetingStartedAt: Date,
        segments: [TaktTimedSpeaker]
    ) -> [TaktTranscriptLine] {
        guard !segments.isEmpty else { return [line] }
        let start = max(0, line.spokenAt.timeIntervalSince(meetingStartedAt))
        let end = max(start, (line.spokenUntil ?? line.spokenAt).timeIntervalSince(meetingStartedAt))
        guard end - start >= 0.6 else { return [line] }
        let words = line.text.split { $0.isWhitespace || $0.isNewline }.map(String.init)
        guard words.count >= 2 else { return [line] }

        var runs: [(cluster: String?, overlap: Bool, words: [String])] = []
        for (index, word) in words.enumerated() {
            let fraction = (Double(index) + 0.5) / Double(words.count)
            let time = start + (end - start) * fraction
            let overlap = isOverlap(at: time, in: segments)
            let cluster = overlap ? nil : clusterID(at: time, in: segments)
            if var last = runs.last, last.cluster == cluster, last.overlap == overlap {
                last.words.append(word)
                runs[runs.count - 1] = last
            } else {
                runs.append((cluster, overlap, [word]))
            }
        }
        guard runs.count > 1 else { return [line] }
        return runs.enumerated().map { index, run in
            let pieceStart = start + (end - start) * Double(index) / Double(runs.count)
            let pieceEnd = start + (end - start) * Double(index + 1) / Double(runs.count)
            var piece = line
            piece.id = UUID()
            piece.text = run.words.joined(separator: " ")
            piece.spokenAt = meetingStartedAt.addingTimeInterval(pieceStart)
            piece.spokenUntil = meetingStartedAt.addingTimeInterval(pieceEnd)
            piece.overlap = run.overlap
            piece.speakerIndex = nil
            return piece
        }
    }

    /// Assigns anonymous speaker indices and turn indices.
    /// Diarization clusters win when present. Otherwise turns split on pauses.
    /// Interjections always keep their own turn. User-typed `speakerLabel` is preserved.
    /// Verbatim `text` and `language` are never rewritten.
    static func assign(
        _ lines: [TaktTranscriptLine],
        pause: TimeInterval = pauseThreshold,
        meetingStartedAt: Date? = nil,
        segments: [TaktTimedSpeaker] = []
    ) -> [TaktTranscriptLine] {
        var clusterMap: [String: Int] = [:]
        var labeled: [TaktTranscriptLine] = []
        let prepared: [TaktTranscriptLine]
        if !segments.isEmpty, let started = meetingStartedAt {
            prepared = lines.flatMap { split($0, meetingStartedAt: started, segments: segments) }
        } else {
            prepared = lines
        }
        for line in prepared {
            var next = line
            if !segments.isEmpty, let started = meetingStartedAt {
                let startOffset = max(0, line.spokenAt.timeIntervalSince(started))
                let endOffset = max(
                    startOffset,
                    (line.spokenUntil ?? line.spokenAt).timeIntervalSince(started)
                )
                // Probe the middle of a timed line so a split that begins on a
                // speaker boundary is not treated as two voices at once.
                let offset = endOffset > startOffset ? (startOffset + endOffset) / 2 : startOffset
                if line.overlap || isOverlap(at: offset, in: segments) {
                    next.overlap = true
                    next.speakerIndex = nil
                } else if let cluster = clusterID(at: offset, in: segments) {
                    next.speakerIndex = anonymousIndex(for: cluster, map: &clusterMap)
                }
            }
            labeled.append(next)
        }

        if segments.isEmpty {
            return assignPauseTurns(labeled, pause: pause)
        }
        return assignClusterTurns(labeled, pause: pause)
    }

    private static func assignPauseTurns(
        _ lines: [TaktTranscriptLine],
        pause: TimeInterval
    ) -> [TaktTranscriptLine] {
        var result: [TaktTranscriptLine] = []
        var turn = 0
        var previous: Date?
        var previousWasInterjection = false
        for (index, var line) in lines.enumerated() {
            let interjection = isInterjection(line.text)
            if index > 0 {
                let gap = previous.map { line.spokenAt.timeIntervalSince($0) } ?? 0
                if interjection || previousWasInterjection || gap > pause || line.overlap {
                    turn += 1
                }
            }
            line.turnIndex = turn
            // A pause is a new turn, not a new person. Voice clustering or
            // diarization assigns Speaker N when the recording can support it.
            if line.overlap {
                line.speakerIndex = nil
            } else if line.speakerIndex == nil {
                line.speakerIndex = 1
            }
            result.append(line)
            previous = line.spokenAt
            previousWasInterjection = interjection
        }
        return result
    }

    private static func assignClusterTurns(
        _ lines: [TaktTranscriptLine],
        pause: TimeInterval
    ) -> [TaktTranscriptLine] {
        var result: [TaktTranscriptLine] = []
        var turn = 0
        var previous: TaktTranscriptLine?
        for var line in lines {
            if line.overlap {
                line.speakerIndex = nil
            } else if line.speakerIndex == nil {
                // Missing coverage is not a new person. Keep the last known
                // speaker so a timing gap cannot mint Speaker 3, Speaker 4, …
                if let previous, let speaker = previous.speakerIndex, !previous.overlap {
                    line.speakerIndex = speaker
                } else {
                    line.speakerIndex = 1
                }
            }

            if let previous {
                let gap = line.spokenAt.timeIntervalSince(previous.spokenAt)
                let speakerChanged = line.speakerIndex != previous.speakerIndex
                if speakerChanged
                    || gap > pause
                    || line.overlap
                    || previous.overlap
                    || isInterjection(line.text)
                    || isInterjection(previous.text) {
                    turn += 1
                }
            }
            line.turnIndex = turn
            result.append(line)
            previous = line
        }
        return result
    }

    /// Remaps a later diarization window onto earlier cluster ids when the same
    /// voice occupies the overlap. Unmatched voices keep a window-local id.
    static func stitch(
        existing: [TaktTimedSpeaker],
        incoming: [TaktTimedSpeaker],
        windowStart: TimeInterval
    ) -> [TaktTimedSpeaker] {
        guard !incoming.isEmpty else { return [] }
        var remap: [String: String] = [:]
        let overlapEnd = existing.map(\.end).max() ?? windowStart
        for span in incoming {
            let absoluteStart = span.start + windowStart
            let absoluteEnd = span.end + windowStart
            guard absoluteStart < overlapEnd else { continue }
            var bestID: String?
            var bestOverlap: TimeInterval = 0
            for prior in existing {
                let start = max(absoluteStart, prior.start)
                let end = min(absoluteEnd, prior.end, overlapEnd)
                let overlap = end - start
                if overlap > bestOverlap {
                    bestOverlap = overlap
                    bestID = prior.clusterID
                }
            }
            if let bestID, bestOverlap >= 0.35 {
                remap[span.clusterID] = bestID
            }
        }
        return incoming.map { span in
            let cluster = remap[span.clusterID] ?? "\(Int((windowStart * 10).rounded()))-\(span.clusterID)"
            return TaktTimedSpeaker(
                clusterID: cluster,
                start: span.start + windowStart,
                end: span.end + windowStart
            )
        }
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
    }
}
