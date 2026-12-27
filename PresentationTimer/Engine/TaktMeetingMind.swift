import Foundation

// MARK: - Meeting mind (rooted, local, learns from this user's recordings)
//
// The assistant does not invent a meeting. It reads the transcript that was actually
// captured, retrieves this user's prior notes and profile, and writes an interpretation
// whose claims point back at those sources. A later neural model conforms to the same
// protocol; the record shape stays.

enum TaktListenSource: String, Codable, Sendable, CaseIterable {
    case iPhoneMicrophone
    case magSafeListener

    var displayName: String {
        switch self {
        case .iPhoneMicrophone: return "iPhone microphone"
        case .magSafeListener: return "MagSafe listener"
        }
    }
}

struct TaktTranscriptLine: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var spokenAt: Date
    /// Verbatim captured speech. Never a paraphrase, summary, or translation.
    var text: String
    var isFinal: Bool
    /// Detected or carried language code. `nil` means the engine could not say.
    var language: String?
    /// User-assigned name. The app never invents a speaker.
    var speakerLabel: String?
    /// Anonymous cluster or pause-turn index (1-based). Never a person's name.
    var speakerIndex: Int?
    var turnIndex: Int
    /// End of this line in the recording, when the engine timed it.
    var spokenUntil: Date?
    /// True when two voices cover this line. The line stays unlabeled.
    var overlap: Bool

    init(
        id: UUID = UUID(),
        spokenAt: Date,
        text: String,
        isFinal: Bool,
        language: String? = nil,
        speakerLabel: String? = nil,
        speakerIndex: Int? = nil,
        turnIndex: Int = 0,
        spokenUntil: Date? = nil,
        overlap: Bool = false
    ) {
        self.id = id
        self.spokenAt = spokenAt
        self.text = text
        self.isFinal = isFinal
        self.language = TaktTranscriptLanguage.normalized(language)
        self.speakerLabel = speakerLabel
        self.speakerIndex = speakerIndex
        self.turnIndex = turnIndex
        self.spokenUntil = spokenUntil
        self.overlap = overlap
    }

    enum CodingKeys: String, CodingKey {
        case id, spokenAt, text, isFinal, language, speakerLabel, speakerIndex, turnIndex
        case spokenUntil, overlap
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        spokenAt = try c.decode(Date.self, forKey: .spokenAt)
        text = try c.decode(String.self, forKey: .text)
        isFinal = try c.decode(Bool.self, forKey: .isFinal)
        language = TaktTranscriptLanguage.normalized(try c.decodeIfPresent(String.self, forKey: .language))
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
        speakerIndex = try c.decodeIfPresent(Int.self, forKey: .speakerIndex)
        turnIndex = try c.decodeIfPresent(Int.self, forKey: .turnIndex) ?? 0
        spokenUntil = try c.decodeIfPresent(Date.self, forKey: .spokenUntil)
        overlap = try c.decodeIfPresent(Bool.self, forKey: .overlap) ?? false
    }
}

struct TaktMeetingRecord: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var title: String
    var startedAt: Date
    var endedAt: Date?
    var source: TaktListenSource
    var lines: [TaktTranscriptLine]
    var interpretation: TaktMeetingInterpretation?
    var consentGrantedAt: Date?
    var audioFileName: String?
    /// How speaker turns were sensed. Labels stay anonymous either way.
    var speakerSense: TaktSpeakerSense?
    /// Last time the live transcript was written. A fresh value does not prove the opening was kept.
    var lastLiveCaptureAt: Date?
    /// True while this unfinished meeting was still supposed to be listening.
    var listeningWasActive: Bool?
    /// On-device sounds heard besides the verbatim transcript: music, laughter, coughs, and similar.
    var soundEvents: [TaktCapturedSound]?

    var transcriptText: String {
        TaktMeetingTools(meeting: self).fullVerbatimTranscript()
    }

    var isUnfinished: Bool { endedAt == nil }

    enum CodingKeys: String, CodingKey {
        case id, title, startedAt, endedAt, source, lines, interpretation, consentGrantedAt, audioFileName, speakerSense
        case lastLiveCaptureAt, listeningWasActive, soundEvents
    }

    init(
        id: UUID,
        title: String,
        startedAt: Date,
        endedAt: Date?,
        source: TaktListenSource,
        lines: [TaktTranscriptLine],
        interpretation: TaktMeetingInterpretation?,
        consentGrantedAt: Date? = nil,
        audioFileName: String? = nil,
        speakerSense: TaktSpeakerSense? = nil,
        lastLiveCaptureAt: Date? = nil,
        listeningWasActive: Bool? = nil,
        soundEvents: [TaktCapturedSound]? = nil
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.source = source
        self.lines = lines
        self.interpretation = interpretation
        self.consentGrantedAt = consentGrantedAt
        self.audioFileName = audioFileName
        self.speakerSense = speakerSense
        self.lastLiveCaptureAt = lastLiveCaptureAt
        self.listeningWasActive = listeningWasActive
        self.soundEvents = soundEvents
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        source = try c.decode(TaktListenSource.self, forKey: .source)
        lines = try c.decode([TaktTranscriptLine].self, forKey: .lines)
        interpretation = try c.decodeIfPresent(TaktMeetingInterpretation.self, forKey: .interpretation)
        consentGrantedAt = try c.decodeIfPresent(Date.self, forKey: .consentGrantedAt)
        audioFileName = try c.decodeIfPresent(String.self, forKey: .audioFileName)
        speakerSense = try c.decodeIfPresent(TaktSpeakerSense.self, forKey: .speakerSense)
        lastLiveCaptureAt = try c.decodeIfPresent(Date.self, forKey: .lastLiveCaptureAt)
        listeningWasActive = try c.decodeIfPresent(Bool.self, forKey: .listeningWasActive)
        soundEvents = try c.decodeIfPresent([TaktCapturedSound].self, forKey: .soundEvents)
    }
}

struct TaktCitedNote: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var text: String
    /// Transcript line or prior knowledge id this note is rooted in.
    var sourceID: String
    var sourceLabel: String

    init(id: UUID = UUID(), text: String, sourceID: String, sourceLabel: String) {
        self.id = id
        self.text = text
        self.sourceID = sourceID
        self.sourceLabel = sourceLabel
    }
}

struct TaktMeetingInterpretation: Equatable, Codable, Sendable {
    var summary: String
    var decisions: [TaktCitedNote]
    var actions: [TaktCitedNote]
    var openQuestions: [TaktCitedNote]
    var remembered: [TaktCitedNote]
    var generatedAt: Date
}

enum TaktKnowledgeKind: String, Codable, Sendable, CaseIterable {
    case meetingExtract
    case person
    case project
    case vocabulary
    case standingDecision
    case userNote

    var displayName: String {
        switch self {
        case .meetingExtract: return "From a meeting"
        case .person: return "Person"
        case .project: return "Project"
        case .vocabulary: return "Vocabulary"
        case .standingDecision: return "Standing decision"
        case .userNote: return "Note"
        }
    }
}

struct TaktKnowledgeCard: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var topic: String
    var note: String
    var meetingID: UUID?
    var learnedAt: Date
    var hitCount: Int
    var kind: TaktKnowledgeKind
    var userEntered: Bool

    init(
        id: UUID,
        topic: String,
        note: String,
        meetingID: UUID?,
        learnedAt: Date,
        hitCount: Int,
        kind: TaktKnowledgeKind = .meetingExtract,
        userEntered: Bool = false
    ) {
        self.id = id
        self.topic = topic
        self.note = note
        self.meetingID = meetingID
        self.learnedAt = learnedAt
        self.hitCount = hitCount
        self.kind = kind
        self.userEntered = userEntered
    }

    enum CodingKeys: String, CodingKey {
        case id, topic, note, meetingID, learnedAt, hitCount, kind, userEntered
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        topic = try c.decode(String.self, forKey: .topic)
        note = try c.decode(String.self, forKey: .note)
        meetingID = try c.decodeIfPresent(UUID.self, forKey: .meetingID)
        learnedAt = try c.decode(Date.self, forKey: .learnedAt)
        hitCount = try c.decode(Int.self, forKey: .hitCount)
        kind = try c.decodeIfPresent(TaktKnowledgeKind.self, forKey: .kind) ?? .meetingExtract
        userEntered = try c.decodeIfPresent(Bool.self, forKey: .userEntered) ?? false
    }
}

protocol TaktMeetingInterpreting: Sendable {
    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingInterpretation
}

enum TaktMeetingTitle {
    /// Blank titles stay unique so unrelated rooms do not share one "Meeting" topic.
    static func resolved(_ raw: String, startedAt: Date) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let stamp = ISO8601DateFormatter().string(from: startedAt)
        return "Meeting \(stamp)"
    }
}

enum TaktTranscriptTurns {
    static let pauseThreshold: TimeInterval = TaktSpeakerTurns.pauseThreshold

    /// Groups consecutive lines into turns when the pause between them is short.
    /// Interjections stay their own turns. Speaker labels stay user-assigned.
    static func assign(
        _ lines: [TaktTranscriptLine],
        pause: TimeInterval = pauseThreshold,
        meetingStartedAt: Date? = nil,
        segments: [TaktTimedSpeaker] = []
    ) -> [TaktTranscriptLine] {
        TaktSpeakerTurns.assign(
            lines,
            pause: pause,
            meetingStartedAt: meetingStartedAt,
            segments: segments
        )
    }
}

/// Deterministic interpreter. Every decision, action, and question is copied from a
/// transcript line. Prior knowledge is attached only when retrieval finds a real card
/// whose words overlap what was actually said.
struct TaktRootedMeetingInterpreter: TaktMeetingInterpreting {
    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingInterpretation {
        let tools = TaktMeetingTools(meeting: meeting)
        let finals = tools.messages()
        let decisions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.isDecision(line.text) else { return nil }
            let quote = tools.quote(for: line)
            return TaktCitedNote(
                text: quote.text,
                sourceID: quote.lineID.uuidString,
                sourceLabel: Self.saidLabel(for: line)
            )
        }
        let decisionIDs = Set(decisions.map(\.sourceID))
        let actions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.isAction(line.text) else { return nil }
            // A decided line stays a decision unless it also assigns work.
            if decisionIDs.contains(line.id.uuidString), !Self.hasOwnershipCue(line.text) { return nil }
            let quote = tools.quote(for: line)
            return TaktCitedNote(
                text: quote.text,
                sourceID: quote.lineID.uuidString,
                sourceLabel: Self.saidLabel(for: line)
            )
        }
        let questions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.isQuestion(line.text) else { return nil }
            let quote = tools.quote(for: line)
            return TaktCitedNote(
                text: quote.text,
                sourceID: quote.lineID.uuidString,
                sourceLabel: Self.askedLabel(for: line)
            )
        }

        let prior = knowledge.filter { $0.meetingID != meeting.id }
        var rag = TaktInMemoryRAGStore()
        for card in prior {
            rag.upsert(
                TaktRAGCorpusBuilder.make(
                    id: card.id.uuidString,
                    kind: .recap,
                    slide: nil,
                    text: "\(card.topic) \(card.note)"
                )
            )
        }
        let transcript = tools.fullVerbatimTranscript()
        let hits = transcript.isEmpty
            ? TaktRAGResult(hits: [], candidateCount: 0)
            : rag.retrieve(TaktRAGQuery(text: transcript, topK: 4, minScore: 0.12, kinds: [.recap]))
        let remembered: [TaktCitedNote] = hits.hits.compactMap { hit in
            guard let card = prior.first(where: { $0.id.uuidString == hit.chunk.id }) else { return nil }
            guard Self.cardOverlapsTranscript(card, transcript: transcript) else { return nil }
            return TaktCitedNote(
                text: card.note,
                sourceID: card.id.uuidString,
                sourceLabel: card.userEntered ? "From your \(card.kind.displayName.lowercased())" : "Remembered from \(card.topic)"
            )
        }

        return TaktMeetingInterpretation(
            summary: Self.summary(
                meeting: meeting,
                finals: finals,
                decisions: decisions,
                actions: actions,
                questions: questions,
                remembered: remembered
            ),
            decisions: decisions,
            actions: actions,
            openQuestions: questions,
            remembered: remembered,
            generatedAt: meeting.endedAt ?? meeting.startedAt
        )
    }

    /// Attribution uses the anonymous cluster or a name the user typed. Never a guessed person.
    static func saidLabel(for line: TaktTranscriptLine) -> String {
        "Said by \(TaktSpeakerTurns.displayName(for: line)) in this meeting"
    }

    static func askedLabel(for line: TaktTranscriptLine) -> String {
        "Asked by \(TaktSpeakerTurns.displayName(for: line)) in this meeting"
    }

    static func isDecision(_ text: String) -> Bool {
        matchesUnnegated(text, any: [
            "decided", "agreed", "going with", "approved", "the decision is",
            "settled on", "let's go with", "lets go with", "we're going with", "we are going with"
        ])
    }

    static func isAction(_ text: String) -> Bool {
        if hasOwnershipCue(text) { return true }
        // A question stays a question unless it also carries an ownership cue.
        if isQuestion(text) { return false }
        let lowered = normalized(text)
        let duty = ["follow", "send", "own", "deliver", "update", "review", "book", "by friday", "by monday", "tomorrow"]
        let promised = duty.contains { containsCue(lowered, $0) && !isNegated(lowered, cue: $0) }
        guard promised else { return false }
        let willCues = ["i will", "i'll", "we will", "we'll", "will"]
        guard let will = willCues.first(where: { containsCue(lowered, $0) && !isNegated(lowered, cue: $0) }) else {
            return false
        }
        // "I will not send" puts the negation after the will cue.
        if let willRange = lowered.range(of: will) {
            let after = String(lowered[willRange.upperBound...])
            if after.hasPrefix(" not ") || after.hasPrefix("n't ") || after.hasPrefix(" never ") {
                return false
            }
        }
        return true
    }

    static func isQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("?") { return true }
        let lowered = normalized(trimmed)
        let first = lowered.split(separator: " ").first.map(String.init) ?? ""
        if ["who", "what", "when", "where", "why", "how", "which"].contains(first) { return true }
        return ["can we", "should we", "could we", "shall we"].contains { lowered.hasPrefix($0) }
    }

    static func hasOwnershipCue(_ text: String) -> Bool {
        matchesUnnegated(text, any: [
            "action item", "follow up", "follow-up", "next step", "owner is",
            "i will own", "i'll own", "assigned to"
        ])
    }

    static func cardOverlapsTranscript(_ card: TaktKnowledgeCard, transcript: String) -> Bool {
        let said = TaktTextTokens.uniqueTokens(of: transcript)
        guard !said.isEmpty else { return false }
        let cardTokens = TaktTextTokens.uniqueTokens(of: "\(card.topic) \(card.note)")
        return cardTokens.contains { token in
            said.contains(token) || TaktTextTokens.matches(token, in: said)
        }
    }

    static func summary(
        meeting: TaktMeetingRecord,
        finals: [TaktTranscriptLine],
        decisions: [TaktCitedNote],
        actions: [TaktCitedNote],
        questions: [TaktCitedNote],
        remembered: [TaktCitedNote]
    ) -> String {
        if finals.isEmpty {
            return "No finished speech was captured, so there is nothing to interpret."
        }
        let duration = TaktTimeDisplay.elapsedClock(
            (meeting.endedAt ?? meeting.startedAt).timeIntervalSince(meeting.startedAt)
        )
        var parts = [
            "\(meeting.title) lasted \(duration) with \(finals.count) captured line\(finals.count == 1 ? "" : "s").",
            threadExplanation(finals)
        ]
        if decisions.isEmpty && actions.isEmpty && questions.isEmpty {
            parts.append("No explicit decision, action, or question was captured.")
            parts.append("The room said: \(quotedTranscript(finals))")
        } else {
            if decisions.isEmpty {
                parts.append("No explicit decision was captured.")
            } else {
                parts.append("What was decided: \(citedNotesExplanation(decisions, finals: finals, verb: "said"))")
                for decision in decisions.prefix(3) {
                    parts.append("Decision: \(decision.text)")
                }
                if decisions.count > 3 {
                    parts.append("\(decisions.count - 3) more decision\(decisions.count - 3 == 1 ? "" : "s") listed below.")
                }
            }
            if !actions.isEmpty {
                parts.append("Actions: \(citedNotesExplanation(actions, finals: finals, verb: "said"))")
                for action in actions.prefix(3) {
                    parts.append("Action: \(action.text)")
                }
                if actions.count > 3 {
                    parts.append("\(actions.count - 3) more action\(actions.count - 3 == 1 ? "" : "s") listed below.")
                }
            }
            if questions.isEmpty {
                parts.append("Nothing was left as an open question.")
            } else {
                parts.append("What is still open: \(citedNotesExplanation(questions, finals: finals, verb: "asked"))")
                for question in questions.prefix(2) {
                    parts.append("Open question: \(question.text)")
                }
            }
        }
        if let memory = remembered.first {
            parts.append("Earlier note: \(memory.text)")
        }
        return parts.joined(separator: "\n")
    }

    /// Opening, turn, and close from captured lines. No literary reading is added.
    static func threadExplanation(_ finals: [TaktTranscriptLine]) -> String {
        let spoken = finals.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let first = spoken.first else {
            return "What happened: nothing finished was captured."
        }
        var bits = ["What happened: \(speakerName(first)) opened with \(quoted(first.text))."]
        if spoken.count >= 3 {
            let turn = spoken[spoken.count / 2]
            if turn.id != first.id, turn.id != spoken.last?.id {
                bits.append("The captured thread turns at \(speakerName(turn)): \(quoted(turn.text)).")
            }
        } else if spoken.count == 2, let second = spoken.last, second.id != first.id {
            bits.append("\(speakerName(second)) then said \(quoted(second.text)).")
        }
        if spoken.count > 1, let last = spoken.last, last.id != first.id {
            bits.append("\(speakerName(last)) closed with \(quoted(last.text)).")
        }
        return bits.joined(separator: " ")
    }

    static func citedNotesExplanation(
        _ notes: [TaktCitedNote],
        finals: [TaktTranscriptLine],
        verb: String
    ) -> String {
        notes.prefix(3).map { note in
            if let line = finals.first(where: { $0.id.uuidString == note.sourceID }) {
                return "\(speakerName(line)) \(verb) \(quoted(line.text))"
            }
            return quoted(note.text)
        }.joined(separator: "; ")
    }

    private static func speakerName(_ line: TaktTranscriptLine) -> String {
        TaktSpeakerTurns.displayName(for: line)
    }

    private static func quoted(_ text: String) -> String {
        "\"\(text.trimmingCharacters(in: .whitespacesAndNewlines))\""
    }

    /// Quotes the captured session, including the opening and the close, so a
    /// recap cannot pretend a trailing window was the whole meeting.
    static func quotedTranscript(_ finals: [TaktTranscriptLine]) -> String {
        let texts = finals.map(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !texts.isEmpty else { return "" }
        if texts.count <= 6 {
            return texts.joined(separator: " ")
        }
        let opening = texts.prefix(2).joined(separator: " ")
        let closing = texts.suffix(2).joined(separator: " ")
        return "\(opening) … \(closing)"
    }

    private static func matchesUnnegated(_ text: String, any cues: [String]) -> Bool {
        let lowered = normalized(text)
        return cues.contains { cue in
            containsCue(lowered, cue) && !isNegated(lowered, cue: cue)
        }
    }

    private static func containsCue(_ lowered: String, _ cue: String) -> Bool {
        var search = lowered.startIndex
        while let range = lowered.range(of: cue, range: search..<lowered.endIndex) {
            let beforeOK = range.lowerBound == lowered.startIndex
                || !isWordCharacter(lowered[lowered.index(before: range.lowerBound)])
            let afterOK = range.upperBound == lowered.endIndex
                || !isWordCharacter(lowered[range.upperBound])
            if beforeOK && afterOK { return true }
            search = range.upperBound
        }
        return false
    }

    private static func isNegated(_ lowered: String, cue: String) -> Bool {
        guard let range = lowered.range(of: cue) else { return false }
        let windowStart = lowered.index(range.lowerBound, offsetBy: -24, limitedBy: lowered.startIndex) ?? lowered.startIndex
        let window = String(lowered[windowStart..<range.lowerBound])
        let markers = [" not ", "n't ", " never ", " no ", " without ", "cannot ", "can't "]
        let padded = " \(window) "
        return markers.contains { padded.contains($0) }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
    }
}

enum TaktKnowledgeLearner {
    /// Turns a finished interpretation into cards the next meeting can retrieve.
    static func cards(from meeting: TaktMeetingRecord, interpretation: TaktMeetingInterpretation) -> [TaktKnowledgeCard] {
        let notes = interpretation.decisions + interpretation.actions
        let topic = TaktMeetingTitle.resolved(meeting.title, startedAt: meeting.startedAt)
        return notes.map { note in
            TaktKnowledgeCard(
                id: UUID(),
                topic: topic,
                note: note.text,
                meetingID: meeting.id,
                learnedAt: interpretation.generatedAt,
                hitCount: 1,
                kind: .meetingExtract,
                userEntered: false
            )
        }
    }

    /// Same topic + same note reinforces the existing card instead of duplicating it.
    static func merge(existing: [TaktKnowledgeCard], learned: [TaktKnowledgeCard]) -> [TaktKnowledgeCard] {
        var result = existing
        for card in learned {
            if let index = result.firstIndex(where: {
                $0.topic.caseInsensitiveCompare(card.topic) == .orderedSame
                    && $0.note.caseInsensitiveCompare(card.note) == .orderedSame
                    && $0.kind == card.kind
            }) {
                result[index].hitCount += 1
                result[index].learnedAt = card.learnedAt
            } else {
                result.append(card)
            }
        }
        return result
    }

    static func sorted(_ cards: [TaktKnowledgeCard]) -> [TaktKnowledgeCard] {
        cards.sorted {
            if $0.hitCount != $1.hitCount { return $0.hitCount > $1.hitCount }
            return $0.learnedAt > $1.learnedAt
        }
    }
}
