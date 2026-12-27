import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device meeting interpreter. When the Foundation Model is available it
/// reads the verbatim transcript and cites captured lines. The rooted
/// interpreter stays the fallback, and the gate still rejects any note that
/// does not quote this meeting.
struct TaktFoundationMeetingInterpreter: TaktLocalChildMeetingInterpreting {
    var capability: TaktMeetingInterpreterCapability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
                ? .localChildModelReady
                : .localChildModelUnavailable
        }
        #endif
        return .localChildModelUnavailable
    }

    func interpret(request: TaktMeetingInterpretationRequest) async throws -> TaktMeetingModelOutput {
        let rooted = TaktRootedMeetingInterpreter().interpret(
            meeting: request.meeting,
            knowledge: request.knowledge
        )
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), capability == .localChildModelReady {
            if let modeled = await TaktFoundationMeetingWriter.write(request: request, rooted: rooted) {
                return modeled
            }
        }
        #endif
        return TaktMeetingModelOutput(interpretation: rooted)
    }
}

enum TaktFoundationMeetingParser {
    static func parse(
        _ raw: String,
        meeting: TaktMeetingRecord,
        rooted: TaktMeetingInterpretation
    ) -> TaktMeetingInterpretation? {
        let lines = meeting.lines.filter(\.isFinal)
        guard !lines.isEmpty else { return nil }
        var summary = ""
        var decisions = rooted.decisions
        var actions = rooted.actions
        var questions = rooted.openQuestions
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.uppercased().hasPrefix("SUMMARY:") {
                summary = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if let cited = citedNote(from: line, prefix: "DECISION", meeting: meeting) {
                decisions = merge(cited, into: decisions)
            } else if let cited = citedNote(from: line, prefix: "ACTION", meeting: meeting) {
                actions = merge(cited, into: actions)
            } else if let cited = citedNote(from: line, prefix: "QUESTION", meeting: meeting) {
                questions = merge(cited, into: questions)
            }
        }
        let citedTexts = (decisions + actions + questions).map(\.text)
        let groundedSummary: String
        if !summary.isEmpty, citedTexts.allSatisfy({ summary.contains($0) }) {
            groundedSummary = summary
        } else if !summary.isEmpty {
            groundedSummary = ([summary] + citedTexts.map { "Cited: \($0)" }).joined(separator: "\n")
        } else {
            groundedSummary = rooted.summary
        }
        guard !groundedSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return TaktMeetingInterpretation(
            summary: groundedSummary,
            decisions: decisions,
            actions: actions,
            openQuestions: questions,
            remembered: rooted.remembered,
            generatedAt: meeting.endedAt ?? meeting.startedAt
        )
    }

    private static func citedNote(
        from line: String,
        prefix: String,
        meeting: TaktMeetingRecord
    ) -> TaktCitedNote? {
        let marker = prefix + " "
        guard line.uppercased().hasPrefix(marker) else { return nil }
        let token = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        let finals = meeting.lines.filter(\.isFinal)
        let source: TaktTranscriptLine?
        if let id = UUID(uuidString: token) {
            source = finals.first { $0.id == id }
        } else if let index = Int(token), finals.indices.contains(index - 1) {
            source = finals[index - 1]
        } else {
            source = finals.first { $0.text == token || $0.text.contains(token) && token.count >= 12 }
        }
        guard let source else { return nil }
        let asked = prefix == "QUESTION"
        return TaktCitedNote(
            text: source.text,
            sourceID: source.id.uuidString,
            sourceLabel: asked
                ? TaktRootedMeetingInterpreter.askedLabel(for: source)
                : TaktRootedMeetingInterpreter.saidLabel(for: source)
        )
    }

    private static func merge(_ note: TaktCitedNote, into notes: [TaktCitedNote]) -> [TaktCitedNote] {
        if notes.contains(where: { $0.sourceID == note.sourceID }) { return notes }
        return notes + [note]
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private enum TaktFoundationMeetingWriter {
    static func write(
        request: TaktMeetingInterpretationRequest,
        rooted: TaktMeetingInterpretation
    ) async -> TaktMeetingModelOutput? {
        let session = LanguageModelSession(
            instructions: """
            You interpret a meeting from the verbatim transcript only.
            Cite lines by number. Do not invent decisions, actions, questions, names, or quotes.
            """
        )
        do {
            let response = try await session.respond(
                to: prompt(for: request),
                options: GenerationOptions(samplingMode: .greedy)
            )
            guard let interpretation = TaktFoundationMeetingParser.parse(
                response.content,
                meeting: request.meeting,
                rooted: rooted
            ) else {
                return nil
            }
            return TaktMeetingModelOutput(interpretation: interpretation)
        } catch {
            return nil
        }
    }

    private static func prompt(for request: TaktMeetingInterpretationRequest) -> String {
        let lines = request.meeting.lines.filter(\.isFinal).enumerated().map { index, line in
            let speaker = TaktSpeakerTurns.displayName(for: line)
            return "LINE \(index + 1) [\(line.id.uuidString)] \(speaker): \(line.text)"
        }.joined(separator: "\n")
        let knowledge = request.knowledge.prefix(6).map { "- \($0.topic): \($0.note)" }.joined(separator: "\n")
        return """
        Meeting: \(request.meeting.title)
        Prior notes:
        \(knowledge.isEmpty ? "(none)" : knowledge)

        Transcript:
        \(lines)

        Return:
        SUMMARY: <what happened, quoting captured lines>
        DECISION <line number>
        ACTION <line number>
        QUESTION <line number>
        """
    }
}
#endif
