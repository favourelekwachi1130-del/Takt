import Combine
import Foundation

/// Application facade for Takt's office model. Published status and briefing
/// stay on the main actor. Indexing, writing, interpretation, and grounding
/// run in `TaktOfficeRuntime`.
@MainActor
final class TaktOfficeModel: ObservableObject {
    static let shared = TaktOfficeModel()

    enum Status: String, Equatable {
        case idle
        case preparing
        case ready
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var briefing: TaktOfficeBriefing = .empty
    private(set) var index = TaktOfficeIndex()

    var isReady: Bool { status == .ready }

    var statusLabel: String {
        switch status {
        case .idle: return "Not loaded"
        case .preparing: return "Loading"
        case .ready: return "Ready"
        }
    }

    func prepare() async {
        guard status != .ready else { return }
        status = .preparing
        TaktOfficeRuntime.warm()
        status = .ready
    }

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        await prepare()
        return try await TaktOfficeRuntime.writePitch(for: brief, index: index)
    }

    func readDeck(_ slides: [TaktPitchSlide]) -> TaktOfficeDeckRead {
        TaktOfficeReasoner.read(deck: slides)
    }

    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard],
        yourName: String
    ) -> TaktMeetingInterpretation {
        TaktOfficeMeetingInterpreter(yourName: yourName).interpret(
            meeting: meeting,
            knowledge: knowledge
        )
    }

    /// Reads finished meetings that still have no interpretation, then writes the briefing.
    func catchUp(
        store: TaktMeetingStore,
        presets: [Preset],
        recapNames: [String],
        yourName: String
    ) async {
        await prepare()
        let name = yourName.trimmingCharacters(in: .whitespacesAndNewlines)
        reindex(meetings: store.meetings, knowledge: store.knowledge, presets: presets)
        for meeting in store.meetings where !meeting.isUnfinished && meeting.interpretation == nil && !meeting.lines.isEmpty {
            var interpreted = meeting
            interpreted.interpretation = interpret(
                meeting: meeting,
                knowledge: store.knowledge,
                yourName: name
            )
            store.updateInterpretation(interpreted)
        }
        reindex(meetings: store.meetings, knowledge: store.knowledge, presets: presets)
        refresh(
            meetings: store.meetings,
            presets: presets,
            recapNames: recapNames,
            yourName: name,
            unfinishedMeetingIDs: store.unfinishedMeetings.map(\.id)
        )
    }

    func refresh(
        meetings: [TaktMeetingRecord],
        presets: [Preset],
        recapNames: [String],
        yourName: String,
        unfinishedMeetingIDs: [UUID]
    ) {
        briefing = TaktOfficeReasoner.briefing(
            meetings: meetings,
            presets: presets,
            recapNames: recapNames,
            yourName: yourName,
            unfinishedMeetingIDs: unfinishedMeetingIDs
        )
    }

    func reindex(
        meetings: [TaktMeetingRecord],
        knowledge: [TaktKnowledgeCard],
        presets: [Preset]
    ) {
        var next = TaktOfficeIndex()
        let slides = presets.flatMap { preset in
            preset.segments.enumerated().map { index, segment in
                TaktPitchSlide(
                    index: index,
                    title: segment.title,
                    text: ([segment.speakerNote] + segment.talkingPoints).joined(separator: "\n")
                )
            }
        }
        next.ingest(slides: slides, meetings: meetings, knowledge: knowledge)
        index = next
    }
}

/// Pitch writer that always runs. It reads each slide, retrieves overlapping
/// office memory, then grounds every line against the slide text.
struct TaktOfficePitchWriter: TaktPitchWriterEngine {
    var index = TaktOfficeIndex()

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        try await TaktOfficeRuntime.writePitch(for: brief, index: index)
    }
}

/// Meeting interpreter that always runs. It reads the meeting tools, keeps
/// cited notes rooted in the transcript, and names tasks assigned to your name.
struct TaktOfficeMeetingInterpreter: TaktMeetingInterpreting, TaktLocalChildMeetingInterpreting {
    var yourName: String?
    var rooted = TaktRootedMeetingInterpreter()

    var capability: TaktMeetingInterpreterCapability { .localChildModelReady }

    init(yourName: String? = nil) {
        self.yourName = yourName
    }

    func interpret(
        meeting: TaktMeetingRecord,
        knowledge: [TaktKnowledgeCard]
    ) -> TaktMeetingInterpretation {
        interpret(
            request: TaktMeetingInterpretationRequest(meeting: meeting, knowledge: knowledge),
            yourName: resolvedName
        )
    }

    func interpret(request: TaktMeetingInterpretationRequest) async throws -> TaktMeetingModelOutput {
        TaktMeetingModelOutput(
            interpretation: interpret(request: request, yourName: resolvedName)
        )
    }

    private var resolvedName: String {
        (yourName ?? TaktUserSettings.displayName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func interpret(
        request: TaktMeetingInterpretationRequest,
        yourName: String
    ) -> TaktMeetingInterpretation {
        TaktOfficeRuntime.interpret(request: request, yourName: yourName)
    }
}

/// Composer that always uses Takt's office model.
enum TaktOfficeComposer {
    static func composeDeck(for brief: TaktPitchBrief) async throws -> TaktPitchDeck {
        try await composeDeck(for: brief, index: TaktOfficeIndex())
    }

    @MainActor
    static func composeDeck(for brief: TaktPitchBrief, using model: TaktOfficeModel) async throws -> TaktPitchDeck {
        try await composeDeck(for: brief, index: model.index)
    }

    static func composeDeck(for brief: TaktPitchBrief, index: TaktOfficeIndex) async throws -> TaktPitchDeck {
        var working = index
        working.ingest(slides: brief.slides)
        return try await TaktPitchDeckComposer(writer: TaktOfficePitchWriter(index: working)).composeDeck(for: brief)
    }
}
