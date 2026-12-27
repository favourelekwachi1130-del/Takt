import Foundation

/// Indexed office memory. Slides, meeting lines, and knowledge cards share one
/// retriever so a pitch can see a prior decision only when the words overlap.
struct TaktOfficeIndex: Sendable {
    private var store = TaktInMemoryRAGStore()

    var chunkCount: Int { store.chunkCount }

    mutating func reset() {
        store.reset()
    }

    mutating func ingest(
        slides: [TaktPitchSlide] = [],
        meetings: [TaktMeetingRecord] = [],
        knowledge: [TaktKnowledgeCard] = []
    ) {
        ingest(slides: slides, deckID: "brief")
        ingestMeetingsAndKnowledge(meetings: meetings, knowledge: knowledge)
    }

    mutating func ingest(slides: [TaktPitchSlide], deckID: String) {
        for slide in slides {
            let text = "\(slide.title) \(slide.text)".trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            store.upsert(
                TaktRAGCorpusBuilder.make(
                    id: "slide.\(deckID).\(slide.index)",
                    kind: .slideText,
                    slide: slide.index,
                    text: text
                )
            )
        }
    }

    mutating func ingestMeetingsAndKnowledge(
        meetings: [TaktMeetingRecord] = [],
        knowledge: [TaktKnowledgeCard] = []
    ) {
        for meeting in meetings where !meeting.isUnfinished {
            for line in meeting.lines where line.isFinal {
                let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                store.upsert(
                    TaktRAGCorpusBuilder.make(
                        id: "meeting.\(meeting.id.uuidString).\(line.id.uuidString)",
                        kind: .transcript,
                        slide: nil,
                        text: text
                    )
                )
            }
            if let interpretation = meeting.interpretation {
                for note in interpretation.decisions + interpretation.actions {
                    store.upsert(
                        TaktRAGCorpusBuilder.make(
                            id: "note.\(note.id.uuidString)",
                            kind: .recap,
                            slide: nil,
                            text: note.text
                        )
                    )
                }
            }
        }
        for card in knowledge {
            let text = card.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            store.upsert(
                TaktRAGCorpusBuilder.make(
                    id: "card.\(card.id.uuidString)",
                    kind: .recap,
                    slide: nil,
                    text: text
                )
            )
        }
    }

    func related(to text: String, topK: Int = 3) -> [TaktRAGHit] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, store.chunkCount > 0 else { return [] }
        return store.retrieve(
            TaktRAGQuery(text: query, topK: topK, minScore: 0.18, kinds: [.transcript, .recap])
        ).hits
    }
}

/// Grounding for office output. A pitch line may coach delivery. It may not
/// invent a number, a claim, or a memory the sources do not contain.
enum TaktOfficeGrounding {
    static let deliveryNote = "Do not read the slide. Say the claim, then the proof."

    static func ground(
        _ pitch: TaktSlidePitch,
        slide: TaktPitchSlide,
        memory: [String] = [],
        neighbor: String = ""
    ) -> TaktSlidePitch {
        let source = sourceText(for: slide)
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return pitch
        }
        var grounded = pitch
        if !isGrounded(pitch.hook, in: source, memory: memory) {
            grounded.hook = fallbackHook(for: slide)
        }
        let kept = pitch.talkingPoints.filter { point in
            point == deliveryNote || isGrounded(point, in: source, memory: memory)
        }
        grounded.talkingPoints = kept.isEmpty ? fallbackPoints(for: slide) : kept
        if !pitch.transition.isEmpty,
           !isGrounded(pitch.transition, in: source, memory: memory + [neighbor, slide.title]) {
            grounded.transition = ""
        }
        return grounded
    }

    static func isGrounded(_ text: String, in source: String, memory: [String] = []) -> Bool {
        let claim = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !claim.isEmpty else { return false }
        if inventedNumber(in: claim, source: source, memory: memory) {
            return false
        }
        if overlaps(claim, source) { return true }
        return memory.contains { overlaps(claim, $0) && overlaps($0, source) }
    }

    static func inventedNumber(in text: String, source: String, memory: [String] = []) -> Bool {
        let allowed = numbers(in: source) + memory.flatMap(numbers(in:))
        return numbers(in: text).contains { number in
            !allowed.contains(number)
        }
    }

    /// Delivery wrappers such as "say the number" are not claims. They are
    /// ignored so a coaching line can stay when the slide already has the fact.
    static let coachingTokens: Set<String> = [
        "number", "appears", "own", "words", "claim", "proof", "open", "close",
        "opening", "closing", "problem", "feels", "able", "already"
    ]

    static func overlaps(_ text: String, _ source: String) -> Bool {
        let said = TaktTextTokens.uniqueTokens(of: source)
        var claim = TaktTextTokens.uniqueTokens(of: text)
        claim.subtract(coachingTokens)
        guard !said.isEmpty else { return false }
        if claim.isEmpty {
            return true
        }
        let hits = claim.filter { token in
            said.contains(token) || TaktTextTokens.matches(token, in: said)
        }
        let needed = claim.count >= 4 ? 2 : 1
        guard hits.count >= needed else { return false }
        return Double(hits.count) / Double(claim.count) >= 0.4
    }

    static func sourceText(for slide: TaktPitchSlide) -> String {
        "\(slide.title) \(slide.text)"
    }

    static func fallbackHook(for slide: TaktPitchSlide) -> String {
        let claim = slide.text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? slide.title
        return claim
    }

    static func fallbackPoints(for slide: TaktPitchSlide) -> [String] {
        let lines = slide.text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.isEmpty {
            return [slide.title, deliveryNote]
        }
        return Array(lines.prefix(3)) + [deliveryNote]
    }

    static func numbers(in text: String) -> [String] {
        let pattern = #"\$?\d[\d,]*(?:\.\d+)?%?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard let inner = Range(match.range, in: text) else { return nil }
            return String(text[inner])
        }
    }
}

/// Domain runtime for the office model. Index, retrieve, write, interpret, ground.
/// No UI, no persistence, no Apple Intelligence.
enum TaktOfficeRuntime {
    static func warm() {
        _ = TaktHashedLexicalEmbedder().embed("takt office model")
        _ = TaktTextTokens.tokens(of: "takt office model")
    }

    static func writePitch(
        for brief: TaktPitchBrief,
        index: TaktOfficeIndex
    ) async throws -> [TaktSlidePitch] {
        let drafted = try await TaktAnalyzedPitchWriter().writePitch(for: brief)
        let reads = brief.slides.map { TaktOfficeReasoner.read(slide: $0) }
        return zip(drafted, brief.slides).enumerated().map { offset, pair in
            let slide = pair.1
            let visible = slide.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let memory = rememberedLines(for: slide, index: index)
            let neighbor = offset + 1 < brief.slides.count
                ? TaktOfficeGrounding.sourceText(for: brief.slides[offset + 1])
                : ""
            guard !visible.isEmpty else {
                return TaktOfficeGrounding.ground(pair.0, slide: slide, memory: memory, neighbor: neighbor)
            }
            let role = TaktSlideRole.role(for: slide.index, count: brief.slides.count)
            let read = reads[offset]
            let nextRead = offset + 1 < reads.count ? reads[offset + 1] : nil
            let spoken = TaktSlidePitch(
                index: slide.index,
                title: slide.title.isEmpty ? pair.0.title : slide.title,
                role: role,
                hook: TaktOfficeReasoner.spokenHook(for: read, role: role, brief: brief),
                talkingPoints: TaktOfficeReasoner.spokenPoints(
                    for: read,
                    role: role,
                    tone: brief.tone,
                    memory: memory
                ),
                transition: TaktOfficeReasoner.spokenTransition(from: read, to: nextRead)
            )
            return TaktOfficeGrounding.ground(spoken, slide: slide, memory: memory, neighbor: neighbor)
        }
    }

    static func interpret(
        request: TaktMeetingInterpretationRequest,
        yourName: String
    ) -> TaktMeetingInterpretation {
        let lines = capturedLines(from: request)
        var meeting = request.meeting
        if meeting.lines.isEmpty {
            meeting.lines = lines
        }
        var interpretation = TaktRootedMeetingInterpreter().interpret(
            meeting: meeting,
            knowledge: priorKnowledge(from: request)
        )
        interpretation = attachToolMemory(
            interpretation,
            request: request,
            meeting: meeting
        )
        interpretation = strengthen(
            interpretation,
            request: request,
            meeting: meeting
        )
        let name = yourName.trimmingCharacters(in: .whitespacesAndNewlines)
        var working = meeting
        working.interpretation = interpretation
        let tasks = assignedTasks(
            in: working,
            yourName: name,
            request: request
        )
        if !tasks.isEmpty {
            let extra = tasks.map { task -> String in
                if let due = TaktOfficeReasoner.duePhrase(in: task.text) {
                    return "Assigned to \(name): \(task.text) (\(due))"
                }
                return "Assigned to \(name): \(task.text)"
            }
            interpretation.summary = ([interpretation.summary] + extra).joined(separator: "\n")
        }
        let gated = TaktMeetingInterpretationGate.accept(
            TaktMeetingModelOutput(interpretation: interpretation),
            meeting: meeting,
            knowledge: priorKnowledge(from: request)
        )
        guard var accepted = gated?.interpretation else {
            return TaktRootedMeetingInterpreter().interpret(
                meeting: meeting,
                knowledge: priorKnowledge(from: request)
            )
        }
        accepted.summary = groundedSummary(
            accepted.summary,
            meeting: meeting,
            yourName: name
        )
        return accepted
    }

    static func groundedSummary(
        _ summary: String,
        meeting: TaktMeetingRecord,
        yourName: String
    ) -> String {
        summary
            .components(separatedBy: .newlines)
            .filter { line in
                summaryLineIsGrounded(line, meeting: meeting, yourName: yourName)
            }
            .joined(separator: "\n")
    }

    static func summaryLineIsGrounded(
        _ line: String,
        meeting: TaktMeetingRecord,
        yourName: String
    ) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.hasPrefix("Assigned to ") {
            return assignedLineIsGrounded(trimmed, meeting: meeting, yourName: yourName)
        }
        if trimmed.hasPrefix("Decision: ") || trimmed.hasPrefix("Action: ") {
            let quoted = String(trimmed.drop(while: { $0 != ":" }).dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return meeting.lines.contains { captured in
                captured.isFinal && (captured.text.contains(quoted) || quoted.contains(captured.text))
            }
        }
        return true
    }

    static func assignedLineIsGrounded(
        _ line: String,
        meeting: TaktMeetingRecord,
        yourName: String
    ) -> Bool {
        if !yourName.isEmpty, !line.localizedCaseInsensitiveContains(yourName) {
            return false
        }
        let payload = line
            .replacingOccurrences(of: #"^Assigned to [^:]+:\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\([^)]+\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { return false }
        return meeting.lines.contains { captured in
            captured.isFinal && (captured.text.contains(payload) || payload.contains(captured.text))
        }
    }

    static func assignedLinesAreGrounded(
        _ summary: String,
        meeting: TaktMeetingRecord,
        yourName: String
    ) -> Bool {
        summary.components(separatedBy: .newlines).allSatisfy { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("Assigned to ") else { return true }
            return assignedLineIsGrounded(trimmed, meeting: meeting, yourName: yourName)
        }
    }

    static func rememberedLines(for slide: TaktPitchSlide, index: TaktOfficeIndex) -> [String] {
        let source = TaktOfficeGrounding.sourceText(for: slide)
        return index.related(to: source).compactMap { hit in
            let text = hit.chunk.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard TaktOfficeGrounding.overlaps(text, source) else { return nil }
            guard !TaktOfficeGrounding.inventedNumber(in: text, source: source) else { return nil }
            return text
        }
    }

    private static func capturedLines(from request: TaktMeetingInterpretationRequest) -> [TaktTranscriptLine] {
        switch request.dispatcher.invoke(.messages) {
        case .lines(let lines):
            return lines
        default:
            return request.tools.messages()
        }
    }

    private static func priorKnowledge(from request: TaktMeetingInterpretationRequest) -> [TaktKnowledgeCard] {
        switch request.dispatcher.invoke(.priorKnowledge) {
        case .knowledge(let cards):
            return cards
        default:
            return request.knowledge
        }
    }

    private static func attachToolMemory(
        _ interpretation: TaktMeetingInterpretation,
        request: TaktMeetingInterpretationRequest,
        meeting: TaktMeetingRecord
    ) -> TaktMeetingInterpretation {
        var next = interpretation
        let transcript: String
        switch request.dispatcher.invoke(.fullVerbatimTranscript) {
        case .text(let text):
            transcript = text
        default:
            transcript = request.tools.fullVerbatimTranscript()
        }
        let prior = priorKnowledge(from: request)
        let remembered: [TaktCitedNote] = prior.compactMap { card in
            guard TaktRootedMeetingInterpreter.cardOverlapsTranscript(card, transcript: transcript) else {
                return nil
            }
            return TaktCitedNote(
                text: card.note,
                sourceID: card.id.uuidString,
                sourceLabel: card.userEntered ? "From your \(card.kind.displayName.lowercased())" : "Remembered from \(card.topic)"
            )
        }
        if next.remembered.isEmpty {
            next.remembered = remembered.filter {
                TaktMeetingInterpretationGate.isGroundedMemory($0, knowledge: prior, meeting: meeting)
            }
        }
        return next
    }

    /// Office interpretation after the rooted pass. Imperatives become cited
    /// actions, answered questions leave the open list, and the summary is
    /// rebuilt from captured lines, turns, and languages.
    private static func strengthen(
        _ interpretation: TaktMeetingInterpretation,
        request: TaktMeetingInterpretationRequest,
        meeting: TaktMeetingRecord
    ) -> TaktMeetingInterpretation {
        var next = interpretation
        let lines = capturedLines(from: request)
        let quotes: [TaktMeetingQuote]
        switch request.dispatcher.invoke(.quotes) {
        case .quotes(let found):
            quotes = found
        default:
            quotes = request.tools.quotes()
        }
        _ = request.dispatcher.invoke(.turns)
        let existingActionIDs = Set(next.actions.map(\.sourceID) + next.decisions.map(\.sourceID))
        for quote in quotes {
            guard let line = lines.first(where: { $0.id == quote.lineID }) else { continue }
            guard isImperativeAction(quote.text) else { continue }
            guard !existingActionIDs.contains(quote.lineID.uuidString) else { continue }
            next.actions.append(
                TaktCitedNote(
                    text: quote.text,
                    sourceID: quote.lineID.uuidString,
                    sourceLabel: TaktRootedMeetingInterpreter.saidLabel(for: line)
                )
            )
        }
        next.openQuestions = next.openQuestions.filter { question in
            !questionWasAnswered(question, in: lines)
        }
        next.summary = TaktRootedMeetingInterpreter.summary(
            meeting: meeting,
            finals: lines,
            decisions: next.decisions,
            actions: next.actions,
            questions: next.openQuestions,
            remembered: next.remembered
        )
        let languages: [String]
        switch request.dispatcher.invoke(.languagesPresent) {
        case .languages(let codes):
            languages = codes.filter { $0 != "und" }
        default:
            languages = request.tools.languagesPresent().filter { $0 != "und" }
        }
        if !languages.isEmpty {
            next.summary += "\nCaptured language: \(languages.joined(separator: ", "))."
        }
        let speakers: [TaktMeetingSpeaker]
        switch request.dispatcher.invoke(.speakers) {
        case .speakers(let found):
            speakers = found
        default:
            speakers = request.tools.speakers()
        }
        let named = speakers.filter(\.userNamed).map(\.label)
        if !named.isEmpty {
            next.summary += "\nNamed speakers: \(named.joined(separator: ", "))."
        }
        return next
    }

    static func isImperativeAction(_ text: String) -> Bool {
        if TaktRootedMeetingInterpreter.isQuestion(text) { return false }
        if TaktRootedMeetingInterpreter.isDecision(text) { return false }
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let first = lowered.split(separator: " ").first.map(String.init) ?? ""
        let verbs = ["send", "book", "update", "review", "share", "draft", "prepare", "email", "call", "follow"]
        if verbs.contains(first) { return true }
        if lowered.hasPrefix("please "), verbs.contains(where: { lowered.contains($0) }) { return true }
        return false
    }

    static func questionWasAnswered(_ question: TaktCitedNote, in lines: [TaktTranscriptLine]) -> Bool {
        guard let index = lines.firstIndex(where: { $0.id.uuidString == question.sourceID }) else {
            return false
        }
        let asked = TaktTextTokens.uniqueTokens(of: question.text)
        guard !asked.isEmpty else { return false }
        for later in lines.suffix(from: index + 1) {
            if TaktRootedMeetingInterpreter.isQuestion(later.text) { continue }
            let said = TaktTextTokens.uniqueTokens(of: later.text)
            let hits = asked.filter { said.contains($0) || TaktTextTokens.matches($0, in: said) }
            if asked.count <= 2, hits.count >= 1 { return true }
            if hits.count >= 2 { return true }
        }
        return false
    }

    private static func assignedTasks(
        in meeting: TaktMeetingRecord,
        yourName: String,
        request: TaktMeetingInterpretationRequest
    ) -> [TaktAssignedTask] {
        guard !yourName.isEmpty else { return [] }
        _ = request.dispatcher.invoke(.search, arguments: ["phrase": yourName])
        _ = request.dispatcher.invoke(.speakers)
        return TaktAssignedTaskFinder.tasks(in: meeting, yourName: yourName).filter { task in
            meeting.lines.contains { $0.text.contains(task.text) || task.text.contains($0.text) }
        }
    }
}
