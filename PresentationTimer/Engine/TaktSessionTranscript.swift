import Foundation

/// Accumulates a meeting transcript for the whole session. Streaming windows may
/// revise the current partial, but earlier finalized speech is never replaced by
/// a later window.
struct TaktSessionTranscript: Equatable, Sendable {
    private(set) var finals: [String] = []
    private(set) var partial: String = ""

    var finalizedText: String {
        finals.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var liveText: String {
        [finalizedText, partial]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    mutating func appendFinal(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if finals.last == trimmed { return }
        finals.append(trimmed)
        partial = ""
    }

    mutating func setPartial(_ text: String) {
        partial = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func commitPartial() {
        appendFinal(partial)
        partial = ""
    }

    /// Prefer a full-recording transcript when live capture only kept a trailing window.
    static func preferred(live: String, recording: String) -> String {
        let liveText = live.trimmingCharacters(in: .whitespacesAndNewlines)
        let recordingText = recording.trimmingCharacters(in: .whitespacesAndNewlines)
        if recordingText.isEmpty { return liveText }
        if liveText.isEmpty { return recordingText }
        if recordingText.count >= liveText.count { return recordingText }
        if liveText.hasSuffix(recordingText), recordingText.count < liveText.count {
            return liveText
        }
        return liveText
    }

    /// Turns a full-recording transcript into meeting lines without dropping the opening.
    /// Words stay verbatim. Language is copied when the engine provided it.
    static func lines(
        from transcript: String,
        startedAt: Date,
        endedAt: Date,
        language: String? = nil
    ) -> [TaktTranscriptLine] {
        let pieces = splitSentences(transcript)
        guard !pieces.isEmpty else { return [] }
        let duration = max(endedAt.timeIntervalSince(startedAt), 0)
        return pieces.enumerated().map { index, text in
            let fraction = pieces.count == 1 ? 1 : Double(index + 1) / Double(pieces.count)
            return TaktTranscriptLine(
                spokenAt: startedAt.addingTimeInterval(duration * fraction),
                text: text,
                isFinal: true,
                language: language
            )
        }
    }

    /// Language-tagged recording windows become verbatim lines. Empty windows are skipped.
    static func lines(
        from chunks: [TaktTranscriptChunk],
        startedAt: Date,
        endedAt: Date
    ) -> [TaktTranscriptLine] {
        let usable = chunks.filter {
            $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !usable.isEmpty else { return [] }
        if usable.count == 1,
           usable[0].audioOffset == nil,
           usable[0].text.contains(where: { ".!?".contains($0) }) {
            return lines(
                from: usable[0].text,
                startedAt: startedAt,
                endedAt: endedAt,
                language: usable[0].language
            )
        }
        let duration = max(endedAt.timeIntervalSince(startedAt), 0)
        var result: [TaktTranscriptLine] = []
        for (index, chunk) in usable.enumerated() {
            let pieces = splitSentences(chunk.text)
            let windowStart: TimeInterval
            let span: TimeInterval
            if let offset = chunk.audioOffset {
                windowStart = max(0, offset)
                if let audioEnd = chunk.audioEnd {
                    span = max(audioEnd - windowStart, 0)
                } else {
                    // A missing end is the spoken line, not every second until
                    // the next speaker starts.
                    let nextOffset = usable.dropFirst(index + 1).compactMap(\.audioOffset).first
                    let words = chunk.text.split { $0.isWhitespace }.count
                    let estimate = min(8, max(0.45, Double(words) * 0.38))
                    let limit = max((nextOffset ?? duration) - windowStart, 0)
                    span = min(estimate, limit)
                }
            } else {
                windowStart = duration * Double(index) / Double(usable.count)
                let windowEnd = duration * Double(index + 1) / Double(usable.count)
                span = max(windowEnd - windowStart, 0)
            }
            for (pieceIndex, text) in pieces.enumerated() {
                let startFraction = pieces.count == 1 ? 0 : Double(pieceIndex) / Double(pieces.count)
                let endFraction = pieces.count == 1 ? 1 : Double(pieceIndex + 1) / Double(pieces.count)
                result.append(
                    TaktTranscriptLine(
                        spokenAt: startedAt.addingTimeInterval(windowStart + span * startFraction),
                        text: text,
                        isFinal: true,
                        language: chunk.language,
                        spokenUntil: startedAt.addingTimeInterval(windowStart + span * endFraction)
                    )
                )
            }
        }
        return result
    }

    /// When a CAF re-read replaces a truncated live transcript, keep recording words
    /// and copy language from overlapping live lines when the file transcript had none.
    static func preservingLanguage(
        recordingLines: [TaktTranscriptLine],
        liveLines: [TaktTranscriptLine]
    ) -> [TaktTranscriptLine] {
        recordingLines.map { line in
            var next = line
            if TaktTranscriptLanguage.normalized(next.language) == nil {
                if let match = liveLines.first(where: { live in
                    live.text.localizedCaseInsensitiveContains(line.text)
                        || line.text.localizedCaseInsensitiveContains(live.text)
                }) {
                    next.language = TaktTranscriptLanguage.normalized(match.language)
                }
            }
            return next
        }
    }

    static func splitSentences(_ transcript: String) -> [String] {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var pieces: [String] = []
        var current = ""
        for character in trimmed {
            current.append(character)
            if ".!?".contains(character) {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { pieces.append(piece) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { pieces.append(tail) }
        return pieces
    }
}

/// Sequential windows that cover every sample from the start of a capture.
/// A trailing suffix window is never treated as the whole recording.
enum TaktAudioChunkPlan {
    static let liveWindowSeconds: TimeInterval = 12
    static let liveOverlapSeconds: TimeInterval = 0.4
    static let fileWindowSeconds: TimeInterval = 24
    static let appleFileWindowSeconds: TimeInterval = 45

    static func ranges(
        sampleCount: Int,
        sampleRate: Double,
        windowSeconds: TimeInterval,
        overlapSeconds: TimeInterval = 0
    ) -> [Range<Int>] {
        guard sampleCount > 0, sampleRate > 0, windowSeconds > 0 else { return [] }
        let window = max(1, Int((windowSeconds * sampleRate).rounded()))
        let overlap = max(0, min(window - 1, Int((overlapSeconds * sampleRate).rounded())))
        let hop = max(1, window - overlap)
        var ranges: [Range<Int>] = []
        var start = 0
        while start < sampleCount {
            let end = min(sampleCount, start + window)
            ranges.append(start..<end)
            if end == sampleCount { break }
            start += hop
        }
        return ranges
    }

    /// True when `ranges` starts at sample 0 and reaches the last sample.
    static func coversEntireCapture(_ ranges: [Range<Int>], sampleCount: Int) -> Bool {
        guard sampleCount > 0 else { return ranges.isEmpty }
        guard let first = ranges.first, let last = ranges.last else { return false }
        guard first.lowerBound == 0, last.upperBound == sampleCount else { return false }
        var covered = 0
        for range in ranges {
            if range.lowerBound > covered { return false }
            covered = max(covered, range.upperBound)
        }
        return covered == sampleCount
    }
}

/// Pure delta helper for a growing confirmed transcript. A rewritten window is
/// appended as new speech; it never wipes earlier session text.
enum TaktConfirmedTranscriptDelta {
    static func consume(confirmed: String, lastConfirmed: inout String) -> String? {
        let text = confirmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != lastConfirmed else { return nil }
        if text.count > lastConfirmed.count, text.hasPrefix(lastConfirmed) {
            let delta = String(text.dropFirst(lastConfirmed.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            lastConfirmed = text
            return delta.isEmpty ? nil : delta
        }
        lastConfirmed = text
        return text
    }

    /// Remainder after stop. Uses the full session transcript, not a trailing window.
    static func remainder(full: String, lastConfirmed: String, liveText: String) -> String? {
        let remainder = full.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remainder.isEmpty else { return nil }
        let live = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        if live.isEmpty { return remainder }
        if remainder == live { return nil }
        if remainder.hasPrefix(lastConfirmed), remainder.count > lastConfirmed.count {
            let delta = String(remainder.dropFirst(lastConfirmed.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !delta.isEmpty, !live.hasSuffix(delta) { return delta }
        }
        if remainder.count > live.count, remainder.hasPrefix(live) || remainder.contains(live) {
            if remainder.hasPrefix(live) {
                let delta = String(remainder.dropFirst(live.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return delta.isEmpty ? nil : delta
            }
        }
        if live.hasSuffix(remainder) || live.contains(remainder) { return nil }
        if remainder.count > live.count { return remainder }
        return nil
    }
}
