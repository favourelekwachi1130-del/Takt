import Foundation

/// One anonymous speaker in a meeting. Names appear only when the user typed them.
struct TaktMeetingSpeaker: Equatable, Sendable, Identifiable {
    var id: Int { speakerIndex }
    var speakerIndex: Int
    var label: String
    var userNamed: Bool
    var lineCount: Int
}

/// A verbatim quote the interpreter can cite. Text is never rewritten.
struct TaktMeetingQuote: Equatable, Sendable {
    var lineID: UUID
    var text: String
    var speakerLabel: String
    var speakerIndex: Int?
    var language: String?
    var spokenAt: Date
}

/// On-device meeting tools. The interpreter and any later local model read these
/// records instead of scraping UI strings. Nothing here leaves the iPhone.
struct TaktMeetingTools: Sendable {
    let meeting: TaktMeetingRecord

    init(meeting: TaktMeetingRecord) {
        self.meeting = meeting
    }

    /// Finished verbatim lines in spoken order.
    func messages() -> [TaktTranscriptLine] {
        meeting.lines
            .filter { $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.spokenAt != rhs.spokenAt { return lhs.spokenAt < rhs.spokenAt }
                return lhs.turnIndex < rhs.turnIndex
            }
    }

    /// Full verbatim transcript. Joins captured words; does not paraphrase or translate.
    func fullVerbatimTranscript() -> String {
        messages().map(\.text).joined(separator: " ")
    }

    /// Chat turns in order, including interjections as their own turns.
    func turns() -> [TaktChatBubble] {
        TaktMeetingChat.clusters(from: messages()).flatMap(\.bubbles)
    }

    func messages(bySpeaker speakerIndex: Int) -> [TaktTranscriptLine] {
        messages().filter { $0.speakerIndex == speakerIndex }
    }

    /// Case-insensitive search over verbatim line text. Returns matching lines, not a rewrite.
    func search(_ phrase: String) -> [TaktTranscriptLine] {
        let needle = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return messages().filter { $0.text.localizedCaseInsensitiveContains(needle) }
    }

    /// Neighboring lines around a captured line, including the line itself.
    func surroundingContext(for lineID: UUID, radius: Int = 2) -> [TaktTranscriptLine] {
        let ordered = messages()
        guard let index = ordered.firstIndex(where: { $0.id == lineID }) else { return [] }
        let span = max(0, radius)
        let start = max(0, index - span)
        let end = min(ordered.count, index + span + 1)
        return Array(ordered[start..<end])
    }

    /// Speakers in first-seen order. Labels are Speaker N or a name the user typed.
    func speakers() -> [TaktMeetingSpeaker] {
        var order: [Int] = []
        var counts: [Int: Int] = [:]
        var labels: [Int: String] = [:]
        var named: [Int: Bool] = [:]
        for line in messages() {
            let index = line.speakerIndex ?? max(line.turnIndex, 0) + 1
            if counts[index] == nil { order.append(index) }
            counts[index, default: 0] += 1
            labels[index] = TaktSpeakerTurns.displayName(for: line)
            let typed = line.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            named[index] = !(typed.isEmpty)
        }
        return order.map { index in
            TaktMeetingSpeaker(
                speakerIndex: index,
                label: labels[index] ?? "Speaker \(index)",
                userNamed: named[index] ?? false,
                lineCount: counts[index] ?? 0
            )
        }
    }

    /// Language codes present, with `und` when a line had no engine language.
    func languagesPresent() -> [String] {
        TaktTranscriptLanguage.present(in: messages())
    }

    func quote(for line: TaktTranscriptLine) -> TaktMeetingQuote {
        TaktMeetingQuote(
            lineID: line.id,
            text: line.text,
            speakerLabel: TaktSpeakerTurns.displayName(for: line),
            speakerIndex: line.speakerIndex,
            language: TaktTranscriptLanguage.normalized(line.language),
            spokenAt: line.spokenAt
        )
    }

    func quotes() -> [TaktMeetingQuote] {
        messages().map(quote(for:))
    }
}
