import Foundation

/// One action from a meeting that belongs to the name you go by.
struct TaktAssignedTask: Equatable, Identifiable, Sendable {
    var id: UUID
    var meetingID: UUID
    var meetingTitle: String
    var text: String
    var sourceLabel: String
    var assignedBecause: String
}

/// Finds tasks assigned to you from meeting transcripts and cited actions.
/// Names come from the name you set and from speaker labels you typed.
/// Takt does not identify people from voice.
enum TaktAssignedTaskFinder {
    static func tasks(
        in meetings: [TaktMeetingRecord],
        yourName: String
    ) -> [TaktAssignedTask] {
        let name = normalizedName(yourName)
        guard !name.isEmpty else { return [] }
        return meetings
            .filter { !$0.isUnfinished }
            .flatMap { tasks(in: $0, yourName: name) }
    }

    static func tasks(in meeting: TaktMeetingRecord, yourName: String) -> [TaktAssignedTask] {
        let name = normalizedName(yourName)
        guard !name.isEmpty else { return [] }
        let actions = meeting.interpretation?.actions ?? rootedActions(in: meeting)
        return actions.compactMap { note in
            guard let reason = assignmentReason(for: note, in: meeting, yourName: name) else {
                return nil
            }
            return TaktAssignedTask(
                id: note.id,
                meetingID: meeting.id,
                meetingTitle: TaktMeetingTitle.resolved(meeting.title, startedAt: meeting.startedAt),
                text: note.text,
                sourceLabel: note.sourceLabel,
                assignedBecause: reason
            )
        }
    }

    static func assignmentReason(
        for note: TaktCitedNote,
        in meeting: TaktMeetingRecord,
        yourName: String
    ) -> String? {
        let name = normalizedName(yourName)
        guard !name.isEmpty else { return nil }
        let line = meeting.lines.first { $0.id.uuidString == note.sourceID }
        let spoken = line?.text ?? note.text
        if mentions(name, in: spoken) {
            return "The line names \(displayName(yourName))."
        }
        if let line, speakerMatches(line, yourName: name) {
            let lowered = spoken.lowercased()
            if lowered.contains("i will") || lowered.contains("i'll") || lowered.contains("i can") {
                return "\(displayName(yourName)) said they would do this."
            }
            if TaktRootedMeetingInterpreter.hasOwnershipCue(spoken) {
                return "This action was spoken by \(displayName(yourName))."
            }
        }
        if let line, addressedOnPreviousLine(line, in: meeting, yourName: name) {
            return "The previous line addresses \(displayName(yourName))."
        }
        return nil
    }

    static func mentions(_ name: String, in text: String) -> Bool {
        let haystack = text.lowercased()
        let needle = name.lowercased()
        guard !needle.isEmpty else { return false }
        if needle.contains(" ") {
            return haystack.contains(needle)
        }
        if containsWord(needle, in: haystack) { return true }
        let first = needle.split(separator: " ").first.map(String.init) ?? ""
        guard first.count >= 3 else { return false }
        return containsWord(first, in: haystack)
    }

    /// Nearby assignment is allowed only when the previous line addresses you.
    /// A passing mention such as "Alex is late" does not take the next action.
    static func addresses(_ name: String, in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        let needle = name.lowercased()
        guard !needle.isEmpty else { return false }
        if lowered.hasPrefix(needle + ",") || lowered.contains(needle + ",") { return true }
        if lowered.contains(needle + " will") || lowered.contains(needle + " should") { return true }
        return false
    }

    private static func addressedOnPreviousLine(
        _ line: TaktTranscriptLine,
        in meeting: TaktMeetingRecord,
        yourName: String
    ) -> Bool {
        let ordered = meeting.lines.filter(\.isFinal)
        guard let index = ordered.firstIndex(where: { $0.id == line.id }), index > 0 else {
            return false
        }
        return addresses(yourName, in: ordered[index - 1].text)
    }

    private static func speakerMatches(_ line: TaktTranscriptLine, yourName: String) -> Bool {
        let label = (line.speakerLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return false }
        return label.caseInsensitiveCompare(yourName) == .orderedSame
            || mentions(yourName, in: label)
    }

    private static func rootedActions(in meeting: TaktMeetingRecord) -> [TaktCitedNote] {
        TaktRootedMeetingInterpreter().interpret(meeting: meeting, knowledge: []).actions
    }

    private static func normalizedName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func displayName(_ raw: String) -> String {
        normalizedName(raw)
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: word))\\b"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
