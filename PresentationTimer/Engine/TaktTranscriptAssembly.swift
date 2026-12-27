import Foundation

/// One engine's contribution to a finished recording. Words, times, and
/// speaker bounds can come from different engines.
struct TaktEngineTranscript: Equatable, Sendable {
    var kind: TaktSpeechEngineKind
    var lines: [TaktTranscriptChunk]
}

/// Builds one verbatim transcript from engines that each won a different measure.
/// Line text stays from the word engine. Times are borrowed only when that line
/// has no engine times of its own. Text from two engines is never stitched.
enum TaktTranscriptAssembly {
    static func combine(
        words: [TaktTranscriptChunk],
        timing: [TaktTranscriptChunk],
        speakerTiming: [TaktTranscriptChunk]
    ) -> [TaktTranscriptChunk] {
        let spoken = words.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !spoken.isEmpty else {
            let timed = timing.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !timed.isEmpty { return timed }
            return speakerTiming.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        return spoken.map { line in
            // Keep times the word engine already measured. Borrow only when
            // that line has no times, so speaker overlap stays on one clock.
            guard !line.hasAudioTimes else { return line }
            let borrowed = bestOverlap(for: line, in: speakerTiming) ?? bestOverlap(for: line, in: timing)
            guard let borrowed, borrowed.hasAudioTimes else { return line }
            var next = line
            next.audioOffset = borrowed.audioOffset
            next.audioEnd = borrowed.audioEnd
            return next
        }
    }

    /// Times used for speaker overlap. Prefer the speaker-timing engine's span
    /// when it overlaps the spoken line. The words stay on the original line.
    static func speakerBounds(
        for line: TaktTranscriptChunk,
        speakerTiming: [TaktTranscriptChunk]
    ) -> (start: TimeInterval, end: TimeInterval)? {
        if let match = bestOverlap(for: line, in: speakerTiming), match.hasAudioTimes,
           let start = match.audioOffset, let end = match.audioEnd {
            return (start, end)
        }
        guard line.hasAudioTimes, let start = line.audioOffset, let end = line.audioEnd else {
            return nil
        }
        return (start, end)
    }

    private static func bestOverlap(
        for line: TaktTranscriptChunk,
        in candidates: [TaktTranscriptChunk]
    ) -> TaktTranscriptChunk? {
        guard let start = line.audioOffset else {
            return candidates.first { $0.hasAudioTimes && $0.text == line.text }
        }
        let end = line.audioEnd ?? start
        var best: TaktTranscriptChunk?
        var bestOverlap: TimeInterval = 0
        for candidate in candidates where candidate.hasAudioTimes {
            guard let otherStart = candidate.audioOffset, let otherEnd = candidate.audioEnd else { continue }
            let overlap = min(end, otherEnd) - max(start, otherStart)
            if overlap > bestOverlap {
                bestOverlap = overlap
                best = candidate
            }
        }
        return best
    }
}
