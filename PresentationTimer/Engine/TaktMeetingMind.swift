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
    var text: String
    var isFinal: Bool
    /// User-assigned name. The app never invents a speaker.
    var speakerLabel: String?
    var turnIndex: Int

    init(
        id: UUID = UUID(),
        spokenAt: Date,
        text: String,
        isFinal: Bool,
        speakerLabel: String? = nil,
        turnIndex: Int = 0
    ) {
        self.id = id
        self.spokenAt = spokenAt
        self.text = text
        self.isFinal = isFinal
        self.speakerLabel = speakerLabel
        self.turnIndex = turnIndex
    }

    enum CodingKeys: String, CodingKey {
        case id, spokenAt, text, isFinal, speakerLabel, turnIndex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        spokenAt = try c.decode(Date.self, forKey: .spokenAt)
        text = try c.decode(String.self, forKey: .text)
        isFinal = try c.decode(Bool.self, forKey: .isFinal)
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
        turnIndex = try c.decodeIfPresent(Int.self, forKey: .turnIndex) ?? 0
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

    var transcriptText: String {
        lines.filter(\.isFinal).map(\.text).joined(separator: " ")
    }

    var isUnfinished: Bool { endedAt == nil }

    enum CodingKeys: String, CodingKey {
        case id, title, startedAt, endedAt, source, lines, interpretation, consentGrantedAt, audioFileName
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
        audioFileName: String? = nil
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
    static let pauseThreshold: TimeInterval = 2.5

    /// Groups consecutive lines into turns when the pause between them is short.
    static func assign(_ lines: [TaktTranscriptLine], pause: TimeInterval = pauseThreshold) -> [TaktTranscriptLine] {
        var result: [TaktTranscriptLine] = []
        var turn = 0
        var previous: Date?
        for var line in lines {
            if let previous, line.spokenAt.timeIntervalSince(previous) > pause {
                turn += 1
            }
            line.turnIndex = turn
            result.append(line)
            previous = line.spokenAt
        }
        return result
    }
}

/// Deterministic interpreter. Every decision, action, and question is copied from a
/// transcript line. Prior knowledge is attached only when retrieval finds a real card.
struct TaktRootedMeetingInterpreter: TaktMeetingInterpreting {
    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingInterpretation {
        let finals = meeting.lines.filter { $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let decisions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.isDecision(line.text) else { return nil }
            return TaktCitedNote(text: line.text, sourceID: line.id.uuidString, sourceLabel: "Said in this meeting")
        }
        let actions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.isAction(line.text) else { return nil }
            return TaktCitedNote(text: line.text, sourceID: line.id.uuidString, sourceLabel: "Said in this meeting")
        }
        let questions = finals.compactMap { line -> TaktCitedNote? in
            guard line.text.contains("?") || Self.matches(line.text, any: ["who will", "what about", "can we"]) else { return nil }
            return TaktCitedNote(text: line.text, sourceID: line.id.uuidString, sourceLabel: "Asked in this meeting")
        }

        var rag = TaktInMemoryRAGStore()
        for card in knowledge {
            rag.upsert(
                TaktRAGCorpusBuilder.make(
                    id: card.id.uuidString,
                    kind: .recap,
                    slide: nil,
                    text: "\(card.topic) \(card.note)"
                )
            )
        }
        let query = [meeting.title, meeting.transcriptText].joined(separator: " ")
        let hits = rag.retrieve(TaktRAGQuery(text: query, topK: 4, minScore: 0.08, kinds: [.recap]))
        let remembered: [TaktCitedNote] = hits.hits.compactMap { hit in
            guard let card = knowledge.first(where: { $0.id.uuidString == hit.chunk.id }) else { return nil }
            return TaktCitedNote(
                text: card.note,
                sourceID: card.id.uuidString,
                sourceLabel: card.userEntered ? "From your \(card.kind.displayName.lowercased())" : "Remembered from \(card.topic)"
            )
        }

        let summary: String
        if finals.isEmpty {
            summary = "No finished speech was captured, so there is nothing to interpret."
        } else {
            var parts = ["\(meeting.title): \(finals.count) captured line\(finals.count == 1 ? "" : "s")."]
            if let decision = decisions.first {
                parts.append("Decision: \(decision.text)")
            }
            if let action = actions.first {
                parts.append("Action: \(action.text)")
            }
            if decisions.isEmpty && actions.isEmpty {
                parts.append(finals.prefix(2).map(\.text).joined(separator: " "))
            }
            if let memory = remembered.first {
                parts.append("Earlier note: \(memory.text)")
            }
            summary = parts.joined(separator: " ")
        }

        return TaktMeetingInterpretation(
            summary: summary,
            decisions: decisions,
            actions: actions,
            openQuestions: questions,
            remembered: remembered,
            generatedAt: meeting.endedAt ?? meeting.startedAt
        )
    }

    static func isDecision(_ text: String) -> Bool {
        matches(text, any: ["decided", "agreed", "going with", "approved", "the decision is"])
    }

    static func isAction(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let ownership = ["action item", "follow up", "follow-up", "next step", "owner is", "i will own", "i'll own", "assigned to"]
        if ownership.contains(where: { lowered.contains($0) }) { return true }
        let casualWill = lowered.contains("i will") || lowered.contains("i'll") || lowered.contains("we will") || lowered.contains("we'll")
        let duty = ["follow", "send", "own", "deliver", "update", "review", "by friday", "by monday", "tomorrow"]
        return casualWill && duty.contains(where: { lowered.contains($0) })
    }

    private static func matches(_ text: String, any cues: [String]) -> Bool {
        let lowered = text.lowercased()
        return cues.contains { lowered.contains($0) }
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
