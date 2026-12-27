import Foundation

/// One slide after the office model has read it. Claims stay inside the slide text.
struct TaktOfficeSlideRead: Equatable, Sendable {
    var index: Int
    var title: String
    var claim: String
    var proof: [String]
    var numbers: [String]
    var ask: String?
    var risk: String?
    var thin: Bool
}

/// A deck read before the pitch is written. Missing pieces are named, not invented.
struct TaktOfficeDeckRead: Equatable, Sendable {
    var slides: [TaktOfficeSlideRead]
    var missingAsk: Bool
    var thinSlideTitles: [String]
    var rehearsalFocus: String

    var headline: String {
        if missingAsk {
            return "This deck never states the ask."
        }
        if let first = thinSlideTitles.first {
            return "\(first) has almost no spoken claim."
        }
        return rehearsalFocus
    }
}

/// A task plus the due language that was actually spoken.
struct TaktOfficeDueTask: Equatable, Identifiable, Sendable {
    var task: TaktAssignedTask
    var duePhrase: String?

    var id: UUID { task.id }
}

/// What the office model wants you to do next. The app only offers actions it can start.
enum TaktOfficeNextAction: Equatable, Sendable {
    case resumeMeeting
    case interpretMeeting(UUID)
    case openMeetings
    case setName
    case rehearse(UUID)
    case uploadPresentation
    case startTalk
    case idle

    var buttonTitle: String {
        switch self {
        case .resumeMeeting: return "Open Meetings"
        case .interpretMeeting: return "Interpret Meeting"
        case .openMeetings: return "Open Meetings"
        case .setName: return "Set Your Name"
        case .rehearse: return "Rehearse this pitch"
        case .uploadPresentation: return "Upload a Presentation"
        case .startTalk: return "Start"
        case .idle: return "Ready"
        }
    }
}

/// The briefing Takt writes without being asked.
struct TaktOfficeBriefing: Equatable, Sendable {
    var headline: String
    var detail: String
    var nextAction: TaktOfficeNextAction
    var tasks: [TaktOfficeDueTask]
    var openQuestions: [String]
    var followUp: String?
    var meetingPrep: String?

    static let empty = TaktOfficeBriefing(
        headline: "Takt is ready.",
        detail: "Upload a presentation, or listen in a meeting.",
        nextAction: .uploadPresentation,
        tasks: [],
        openQuestions: [],
        followUp: nil,
        meetingPrep: nil
    )
}

/// On-device office reasoning. It reads slide text and captured meeting lines.
/// It does not invent numbers, names, decisions, or due dates.
enum TaktOfficeReasoner {
    static func read(deck slides: [TaktPitchSlide]) -> TaktOfficeDeckRead {
        let reads = slides.map { read(slide: $0) }
        let missingAsk = !reads.contains { $0.ask != nil }
        let thin = reads.filter(\.thin).map(\.title)
        let focus: String
        if let ask = reads.compactMap(\.ask).last {
            focus = "Land the ask: \(ask)"
        } else if let claim = reads.first?.claim, !claim.isEmpty {
            focus = "Open on: \(claim)"
        } else {
            focus = "Give each slide one spoken claim."
        }
        return TaktOfficeDeckRead(
            slides: reads,
            missingAsk: missingAsk && slides.count > 1,
            thinSlideTitles: thin,
            rehearsalFocus: focus
        )
    }

    static func read(slide: TaktPitchSlide) -> TaktOfficeSlideRead {
        let lines = spokenLines(in: slide.text)
        let claim = lines.first ?? slide.title
        let proof = Array(lines.dropFirst().prefix(3))
        let numbers = numbers(in: slide.text + " " + slide.title)
        let ask = lines.first(where: isAsk) ?? (isAsk(slide.title) ? slide.title : nil)
        let risk = lines.first(where: isRisk)
        let thin = slide.text.trimmingCharacters(in: .whitespacesAndNewlines).count < 18
        return TaktOfficeSlideRead(
            index: slide.index,
            title: slide.title.isEmpty ? "Slide \(slide.index + 1)" : slide.title,
            claim: claim,
            proof: proof,
            numbers: numbers,
            ask: ask,
            risk: risk,
            thin: thin
        )
    }

    static func duePhrase(in text: String) -> String? {
        let lowered = text.lowercased()
        let phrases = [
            "end of day", "this afternoon", "this morning", "next week", "this week",
            "tomorrow", "tonight", "today",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        ]
        if let hit = phrases.first(where: { containsWord($0, in: lowered) || lowered.contains($0) }) {
            return hit
        }
        if let range = lowered.range(of: #"\bby [a-z0-9]+(?: [a-z0-9]+)?"#, options: .regularExpression) {
            return String(lowered[range])
        }
        return nil
    }

    static func dueTasks(from tasks: [TaktAssignedTask]) -> [TaktOfficeDueTask] {
        tasks.map { TaktOfficeDueTask(task: $0, duePhrase: duePhrase(in: $0.text)) }
            .sorted { lhs, rhs in
                switch (lhs.duePhrase, rhs.duePhrase) {
                case (.some, .none): return true
                case (.none, .some): return false
                default: return lhs.task.text < rhs.task.text
                }
            }
    }

    static func followUp(for meeting: TaktMeetingRecord, yourName: String) -> String? {
        guard let interpretation = meeting.interpretation else { return nil }
        let title = TaktMeetingTitle.resolved(meeting.title, startedAt: meeting.startedAt)
        var lines = ["Follow-up from \(title)"]
        if !interpretation.decisions.isEmpty {
            lines.append("Decided")
            lines.append(contentsOf: interpretation.decisions.prefix(4).map { "- \($0.text)" })
        }
        let tasks = TaktAssignedTaskFinder.tasks(in: meeting, yourName: yourName)
        if !tasks.isEmpty {
            let name = yourName.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append(name.isEmpty ? "Assigned" : "Assigned to \(name)")
            lines.append(contentsOf: tasks.prefix(4).map { task in
                if let due = duePhrase(in: task.text) {
                    return "- \(task.text) (\(due))"
                }
                return "- \(task.text)"
            })
        } else if !interpretation.actions.isEmpty {
            lines.append("Actions")
            lines.append(contentsOf: interpretation.actions.prefix(4).map { "- \($0.text)" })
        }
        if !interpretation.openQuestions.isEmpty {
            lines.append("Still open")
            lines.append(contentsOf: interpretation.openQuestions.prefix(3).map { "- \($0.text)" })
        }
        guard lines.count > 1 else { return nil }
        return lines.joined(separator: "\n")
    }

    static func meetingPrep(from meeting: TaktMeetingRecord, yourName: String) -> String? {
        guard let interpretation = meeting.interpretation else { return nil }
        var lines = ["Before the next meeting"]
        let tasks = TaktAssignedTaskFinder.tasks(in: meeting, yourName: yourName)
        if !tasks.isEmpty {
            lines.append("Close what you own:")
            lines.append(contentsOf: tasks.prefix(3).map { "- \($0.text)" })
        }
        if !interpretation.openQuestions.isEmpty {
            lines.append("Questions still open:")
            lines.append(contentsOf: interpretation.openQuestions.prefix(3).map { "- \($0.text)" })
        }
        if interpretation.decisions.isEmpty, tasks.isEmpty, interpretation.openQuestions.isEmpty {
            return nil
        }
        if interpretation.decisions.isEmpty {
            lines.append("Nothing was decided in the last meeting.")
        }
        return lines.joined(separator: "\n")
    }

    static func briefing(
        meetings: [TaktMeetingRecord],
        presets: [Preset],
        recapNames: [String],
        yourName: String,
        unfinishedMeetingIDs: [UUID]
    ) -> TaktOfficeBriefing {
        let name = yourName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finished = meetings.filter { !$0.isUnfinished }
        let needsInterpret = finished.filter { $0.interpretation == nil && !$0.lines.isEmpty }
        let tasks = dueTasks(from: TaktAssignedTaskFinder.tasks(in: meetings, yourName: name))
        let latest = finished.first
        let questions = latest?.interpretation?.openQuestions.prefix(3).map(\.text) ?? []
        let followUp = latest.flatMap { followUp(for: $0, yourName: name) }
        let prep = latest.flatMap { meetingPrep(from: $0, yourName: name) }
        let nextPreset = presets.first
        let rehearsed = Set(recapNames.map { $0.lowercased() })
        let unrehearsedPitch = presets.first { preset in
            !preset.segments.allSatisfy(\.talkingPoints.isEmpty)
                && !rehearsed.contains(preset.name.lowercased())
        }

        let next: TaktOfficeNextAction
        let headline: String
        let detail: String
        if !unfinishedMeetingIDs.isEmpty {
            next = .resumeMeeting
            headline = "A meeting recording is unfinished."
            detail = "Resume listening, interpret what was captured, or discard it."
        } else if let meeting = needsInterpret.first {
            next = .interpretMeeting(meeting.id)
            headline = "\(TaktMeetingTitle.resolved(meeting.title, startedAt: meeting.startedAt)) is waiting to be read."
            detail = "Takt can interpret the stored transcript and list what you own."
        } else if name.isEmpty, finished.contains(where: { !($0.interpretation?.actions.isEmpty ?? true) }) {
            next = .setName
            headline = "Set the name you go by."
            detail = "Takt then lists meeting tasks assigned to that name."
        } else if let due = tasks.first(where: { $0.duePhrase != nil }) ?? tasks.first {
            next = .openMeetings
            if let phrase = due.duePhrase {
                headline = "Due \(phrase): \(due.task.text)"
            } else {
                headline = "A meeting task is assigned to \(name)."
            }
            detail = due.task.text
        } else if let pitch = unrehearsedPitch {
            next = .rehearse(pitch.id)
            headline = "\(pitch.name) has a pitch that has not been rehearsed."
            detail = "Run it once with the vocal coach before the room hears it."
        } else if nextPreset == nil {
            next = .uploadPresentation
            headline = "Upload a presentation."
            detail = "Takt reads the slides on this iPhone and writes the pitch."
        } else if let nextPreset {
            next = .startTalk
            headline = "\(nextPreset.name) is ready."
            detail = "Start the talk, or upload a presentation to write a new pitch."
        } else {
            next = .idle
            headline = "Takt is ready."
            detail = "Upload a presentation, or listen in a meeting."
        }

        return TaktOfficeBriefing(
            headline: headline,
            detail: detail,
            nextAction: next,
            tasks: tasks,
            openQuestions: Array(questions),
            followUp: followUp,
            meetingPrep: prep
        )
    }

    static func spokenHook(for read: TaktOfficeSlideRead, role: TaktSlideRole, brief: TaktPitchBrief) -> String {
        let audience = brief.audience.trimmingCharacters(in: .whitespacesAndNewlines)
        let room = audience.isEmpty ? "the room" : audience
        switch (brief.tone, role) {
        case (.investor, .opening):
            return "Open with the problem \(room) already feels: \(read.claim)"
        case (.investor, .closing):
            return "Ask \(room) for this: \(read.ask ?? read.claim)"
        case (.lecture, .opening):
            return "Name what \(room) will be able to do: \(read.claim)"
        case (.celebration, .closing):
            return "Leave \(room) with this: \(read.claim)"
        case (_, .opening):
            return "Open on this: \(read.claim)"
        case (_, .closing):
            return "Close on this: \(read.ask ?? read.claim)"
        case (_, .core):
            if let number = read.numbers.first {
                return "Land the number, then the claim: \(number). \(read.claim)"
            }
            return "Land this in your own words: \(read.claim)"
        }
    }

    static func spokenPoints(for read: TaktOfficeSlideRead, role: TaktSlideRole) -> [String] {
        var points: [String] = []
        if !read.claim.isEmpty {
            points.append(read.claim)
        }
        points.append(contentsOf: read.proof)
        for number in read.numbers where !points.contains(where: { $0.contains(number) }) {
            points.append("Say the number as it appears: \(number)")
        }
        if let risk = read.risk, !points.contains(risk) {
            points.append(risk)
        }
        if role == .closing, let ask = read.ask, !points.contains(ask) {
            points.append(ask)
        }
        if points.isEmpty {
            points = [read.title]
        }
        var clipped = Array(points.prefix(4))
        if clipped.count < 4 {
            clipped.append("Do not read the slide. Say the claim, then the proof.")
        }
        return clipped
    }

    static func spokenTransition(from current: TaktOfficeSlideRead, to next: TaktOfficeSlideRead?) -> String {
        guard let next else { return "" }
        if let ask = current.ask {
            return "That is the ask. Next: \(next.title)."
        }
        return "Next slide: \(next.title). \(next.claim)"
    }

    private static func spokenLines(in text: String) -> [String] {
        let bullets = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line -> String in
                var value = line
                for prefix in ["- ", "• ", "* ", "– "] where value.hasPrefix(prefix) {
                    value = String(value.dropFirst(prefix.count))
                }
                return value.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
        if bullets.count > 1 { return bullets }
        let sentences = text
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 8 }
        return sentences.isEmpty ? bullets : sentences
    }

    private static func numbers(in text: String) -> [String] {
        let pattern = #"\$?\d[\d,]*(?:\.\d+)?%?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches: [String] = regex.matches(in: text, options: [], range: range).compactMap { match in
            guard let inner = Range(match.range, in: text) else { return nil }
            return String(text[inner])
        }
        return Array(matches.prefix(3))
    }

    private static func isAsk(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let cues = ["ask", "fund", "approve", "pilot", "sign", "buy", "decide", "need you to", "the ask"]
        return cues.contains { lowered.contains($0) }
    }

    private static func isRisk(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let cues = ["risk", "unless", "without", "fail", "lose", "lost"]
        return cues.contains { lowered.contains($0) }
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: word))\\b"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
