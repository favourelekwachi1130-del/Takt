import Foundation

// MARK: - Meeting mind (rooted, local, learns from this user's recordings)
//
// The assistant does not invent a meeting. It reads the transcript that was actually
// captured, retrieves this user's prior notes, and writes an interpretation whose
// claims point back at those sources. A later neural model conforms to the same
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

    init(id: UUID = UUID(), spokenAt: Date, text: String, isFinal: Bool) {
        self.id = id
        self.spokenAt = spokenAt
        self.text = text
        self.isFinal = isFinal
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

    var transcriptText: String {
        lines.filter(\.isFinal).map(\.text).joined(separator: " ")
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

struct TaktKnowledgeCard: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var topic: String
    var note: String
    var meetingID: UUID
    var learnedAt: Date
    var hitCount: Int
}

protocol TaktMeetingInterpreting: Sendable {
    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingInterpretation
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
            guard Self.matches(line.text, any: Self.decisionCues) else { return nil }
            return TaktCitedNote(text: line.text, sourceID: line.id.uuidString, sourceLabel: "Said in this meeting")
        }
        let actions = finals.compactMap { line -> TaktCitedNote? in
            guard Self.matches(line.text, any: Self.actionCues) else { return nil }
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
                sourceLabel: "Remembered from \(card.topic)"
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

    private static let decisionCues = ["decided", "we will", "we'll", "agreed", "going with", "approved"]
    private static let actionCues = ["action", "follow up", "follow-up", "i will", "i'll", "owner", "by friday", "next step"]

    private static func matches(_ text: String, any cues: [String]) -> Bool {
        let lowered = text.lowercased()
        return cues.contains { lowered.contains($0) }
    }
}

enum TaktKnowledgeLearner {
    /// Turns a finished interpretation into cards the next meeting can retrieve.
    static func cards(from meeting: TaktMeetingRecord, interpretation: TaktMeetingInterpretation) -> [TaktKnowledgeCard] {
        let notes = interpretation.decisions + interpretation.actions
        let topic = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.map { note in
            TaktKnowledgeCard(
                id: UUID(),
                topic: topic.isEmpty ? "Meeting" : topic,
                note: note.text,
                meetingID: meeting.id,
                learnedAt: interpretation.generatedAt,
                hitCount: 1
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
            }) {
                result[index].hitCount += 1
                result[index].learnedAt = card.learnedAt
            } else {
                result.append(card)
            }
        }
        return result
    }
}
