import Foundation

// MARK: - Local child-model interpreter slot
//
// Deterministic rooted interpretation is the default and the fallback.
// Takt's office model plugs in here and stays ready on this iPhone.
// Meeting audio never leaves the iPhone. The model, when present,
// receives structured meeting tools and prior knowledge cards — never UI
// strings — and may call those tools by name. Every decision, action, and
// question must cite a captured verbatim line and speaker label. Ungrounded
// notes are rejected and the rooted interpreter runs instead. Knowledge is
// written only from grounded notes or from model-proposed cards that match
// the transcript or an existing card.

/// Whether a local child interpreter can run. UI, if it mentions this at all,
/// says "On-device interpretation".
enum TaktMeetingInterpreterCapability: String, Equatable, Sendable {
    case rootedFallback
    case localChildModelReady
    case officeRuntimeReady
    case localChildModelUnavailable
    case localChildModelNotInstalled
    case localChildModelFailed

    /// True when a child or office interpreter may run instead of rooted fallback.
    var canRunLocalInterpreter: Bool {
        self == .localChildModelReady || self == .officeRuntimeReady
    }

    var usesRootedInterpreter: Bool {
        !canRunLocalInterpreter
    }

    /// Generic status copy. Never a model or SDK brand name.
    var userFacingStatus: String {
        "On-device interpretation"
    }
}

/// Named tools a later local model may list and invoke over the meeting record.
enum TaktMeetingToolName: String, CaseIterable, Sendable {
    case messages
    case fullVerbatimTranscript
    case turns
    case messagesBySpeaker
    case search
    case surroundingContext
    case speakers
    case languagesPresent
    case quotes
    case priorKnowledge
}

struct TaktMeetingToolDescriptor: Equatable, Sendable, Identifiable {
    var id: String { name.rawValue }
    var name: TaktMeetingToolName
    var summary: String
}

struct TaktMeetingToolCall: Equatable, Sendable {
    var name: TaktMeetingToolName
    var arguments: [String: String]

    init(name: TaktMeetingToolName, arguments: [String: String] = [:]) {
        self.name = name
        self.arguments = arguments
    }
}

/// Structured tool output. Text is verbatim captured speech or stored knowledge.
enum TaktMeetingToolResult: Equatable, Sendable {
    case lines([TaktTranscriptLine])
    case text(String)
    case turns([TaktChatBubble])
    case speakers([TaktMeetingSpeaker])
    case languages([String])
    case quotes([TaktMeetingQuote])
    case knowledge([TaktKnowledgeCard])
    case failed(String)
}

/// Dispatches named tool calls against the local meeting record.
struct TaktMeetingToolDispatcher: Sendable {
    let meeting: TaktMeetingRecord
    let knowledge: [TaktKnowledgeCard]
    private let tools: TaktMeetingTools

    init(meeting: TaktMeetingRecord, knowledge: [TaktKnowledgeCard] = []) {
        self.meeting = meeting
        self.knowledge = knowledge
        self.tools = TaktMeetingTools(meeting: meeting)
    }

    func listTools() -> [TaktMeetingToolDescriptor] {
        [
            .init(name: .messages, summary: "Finished verbatim lines in spoken order."),
            .init(name: .fullVerbatimTranscript, summary: "Joined verbatim transcript. Not a paraphrase."),
            .init(name: .turns, summary: "Chat turns, including interjections."),
            .init(name: .messagesBySpeaker, summary: "Verbatim lines for one anonymous speaker index."),
            .init(name: .search, summary: "Case-insensitive search over verbatim line text."),
            .init(name: .surroundingContext, summary: "Neighboring lines around a captured line id."),
            .init(name: .speakers, summary: "Speakers in first-seen order. Names only if the user typed them."),
            .init(name: .languagesPresent, summary: "Language codes present on captured lines."),
            .init(name: .quotes, summary: "Verbatim quotes with speaker labels."),
            .init(name: .priorKnowledge, summary: "Knowledge cards from earlier meetings and notes.")
        ]
    }

    func invoke(_ name: TaktMeetingToolName, arguments: [String: String] = [:]) -> TaktMeetingToolResult {
        invoke(TaktMeetingToolCall(name: name, arguments: arguments))
    }

    func invoke(_ call: TaktMeetingToolCall) -> TaktMeetingToolResult {
        switch call.name {
        case .messages:
            return .lines(tools.messages())
        case .fullVerbatimTranscript:
            return .text(tools.fullVerbatimTranscript())
        case .turns:
            return .turns(tools.turns())
        case .messagesBySpeaker:
            guard let raw = call.arguments["speakerIndex"], let index = Int(raw) else {
                return .failed("speakerIndex is required.")
            }
            return .lines(tools.messages(bySpeaker: index))
        case .search:
            return .lines(tools.search(call.arguments["phrase"] ?? ""))
        case .surroundingContext:
            guard let raw = call.arguments["lineID"], let id = UUID(uuidString: raw) else {
                return .failed("lineID is required.")
            }
            let radius = Int(call.arguments["radius"] ?? "") ?? 2
            return .lines(tools.surroundingContext(for: id, radius: radius))
        case .speakers:
            return .speakers(tools.speakers())
        case .languagesPresent:
            return .languages(tools.languagesPresent())
        case .quotes:
            return .quotes(tools.quotes())
        case .priorKnowledge:
            return .knowledge(knowledge.filter { $0.meetingID != meeting.id })
        }
    }

    func invoke(name: String, arguments: [String: String] = [:]) -> TaktMeetingToolResult {
        guard let tool = TaktMeetingToolName(rawValue: name) else {
            return .failed("Unknown tool.")
        }
        return invoke(TaktMeetingToolCall(name: tool, arguments: arguments))
    }
}

/// Structured inputs for a later local child interpreter. No UI strings.
struct TaktMeetingInterpretationRequest: Sendable {
    var meeting: TaktMeetingRecord
    var tools: TaktMeetingTools
    var knowledge: [TaktKnowledgeCard]
    var dispatcher: TaktMeetingToolDispatcher

    init(meeting: TaktMeetingRecord, knowledge: [TaktKnowledgeCard]) {
        self.meeting = meeting
        self.tools = TaktMeetingTools(meeting: meeting)
        self.knowledge = knowledge
        self.dispatcher = TaktMeetingToolDispatcher(meeting: meeting, knowledge: knowledge)
    }
}

/// Output a later local child model may return. Notes still have to cite lines.
struct TaktMeetingModelOutput: Equatable, Sendable {
    var interpretation: TaktMeetingInterpretation
    var proposedKnowledge: [TaktKnowledgeCard]

    init(
        interpretation: TaktMeetingInterpretation,
        proposedKnowledge: [TaktKnowledgeCard] = []
    ) {
        self.interpretation = interpretation
        self.proposedKnowledge = proposedKnowledge
    }
}

/// Plug-in surface for the on-device child interpreter.
protocol TaktLocalChildMeetingInterpreting: Sendable {
    var capability: TaktMeetingInterpreterCapability { get }
    func interpret(request: TaktMeetingInterpretationRequest) async throws -> TaktMeetingModelOutput
}

/// Accepts a model result only when every cited note is rooted in this meeting.
enum TaktMeetingInterpretationGate {
    static func accept(
        _ output: TaktMeetingModelOutput,
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingModelOutput? {
        let interpretation = output.interpretation
        guard !interpretation.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let notes = interpretation.decisions + interpretation.actions + interpretation.openQuestions
        guard notes.allSatisfy({ isGroundedNote($0, in: meeting) }) else { return nil }
        guard interpretation.remembered.allSatisfy({ isGroundedMemory($0, knowledge: knowledge, meeting: meeting) }) else {
            return nil
        }
        let acceptedCards = TaktKnowledgeLearner.acceptedProposals(
            output.proposedKnowledge,
            meeting: meeting,
            existing: knowledge
        )
        return TaktMeetingModelOutput(interpretation: interpretation, proposedKnowledge: acceptedCards)
    }

    /// A decision, action, or question must quote a captured line and name that speaker.
    static func isGroundedNote(_ note: TaktCitedNote, in meeting: TaktMeetingRecord) -> Bool {
        if TaktKnowledgeLearner.isUserSettled(note) {
            return !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let lineID = UUID(uuidString: note.sourceID) else { return false }
        guard let line = meeting.lines.first(where: { $0.id == lineID && $0.isFinal }) else { return false }
        guard line.text.contains(text) else { return false }
        let speaker = TaktSpeakerTurns.displayName(for: line)
        return note.sourceLabel.localizedCaseInsensitiveContains(speaker)
    }

    static func isGroundedMemory(
        _ note: TaktCitedNote,
        knowledge: [TaktKnowledgeCard],
        meeting: TaktMeetingRecord
    ) -> Bool {
        guard let card = knowledge.first(where: { $0.id.uuidString == note.sourceID }) else { return false }
        guard card.meetingID != meeting.id else { return false }
        return note.text == card.note
    }
}

/// Default interpreter slot. Rooted interpretation runs unless a ready child
/// model returns a fully grounded result.
struct TaktMeetingInterpreterSlot: Sendable {
    var rooted: TaktRootedMeetingInterpreter
    var child: (any TaktLocalChildMeetingInterpreting)?

    init(
        rooted: TaktRootedMeetingInterpreter = TaktRootedMeetingInterpreter(),
        child: (any TaktLocalChildMeetingInterpreting)? = nil
    ) {
        self.rooted = rooted
        self.child = child
    }

    var capability: TaktMeetingInterpreterCapability {
        guard let child else { return .localChildModelNotInstalled }
        return child.capability
    }

    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) async -> (interpretation: TaktMeetingInterpretation, proposedKnowledge: [TaktKnowledgeCard]) {
        let fallback = rooted.interpret(meeting: meeting, knowledge: knowledge)
        guard let child, child.capability.canRunLocalInterpreter else {
            return (fallback, [])
        }
        let request = TaktMeetingInterpretationRequest(meeting: meeting, knowledge: knowledge)
        do {
            let output = try await child.interpret(request: request)
            if let accepted = TaktMeetingInterpretationGate.accept(output, meeting: meeting, knowledge: knowledge) {
                return (accepted.interpretation, accepted.proposedKnowledge)
            }
        } catch {
            // Child model failed. Rooted interpretation stays the meeting record.
        }
        return (fallback, [])
    }
}

extension TaktKnowledgeLearner {
    static func isUserSettled(_ note: TaktCitedNote) -> Bool {
        note.sourceLabel == "Confirmed by you" || note.sourceLabel == "Corrected by you"
    }

    /// Cards learned from cited notes that still quote this meeting.
    static func groundedCards(
        from meeting: TaktMeetingRecord,
        interpretation: TaktMeetingInterpretation
    ) -> [TaktKnowledgeCard] {
        let notes = (interpretation.decisions + interpretation.actions).filter {
            TaktMeetingInterpretationGate.isGroundedNote($0, in: meeting)
        }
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

    /// A future child model may propose cards. They are kept only when the
    /// note is in the transcript or matches a card this iPhone already holds.
    static func acceptedProposals(
        _ proposed: [TaktKnowledgeCard],
        meeting: TaktMeetingRecord,
        existing: [TaktKnowledgeCard]
    ) -> [TaktKnowledgeCard] {
        let transcript = TaktMeetingTools(meeting: meeting).fullVerbatimTranscript()
        return proposed.compactMap { card in
            let note = card.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !note.isEmpty else { return nil }
            if transcript.localizedCaseInsensitiveContains(note) {
                var grounded = card
                grounded.meetingID = meeting.id
                grounded.userEntered = false
                return grounded
            }
            if existing.contains(where: {
                $0.topic.caseInsensitiveCompare(card.topic) == .orderedSame
                    && $0.note.caseInsensitiveCompare(card.note) == .orderedSame
            }) {
                return card
            }
            return nil
        }
    }
}
