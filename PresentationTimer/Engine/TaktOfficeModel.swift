import Combine
import Foundation

/// Takt's on-device office model. It reads presentations, writes pitches,
/// interprets meetings, finds tasks assigned to your name, and briefs you
/// without waiting to be asked. It runs on this iPhone on every supported OS.
/// Apple's Foundation Model is not required.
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
        // The office model is local code and on-device analyzers. Loading it
        // does not wait for Apple Intelligence or a network model download.
        status = .ready
    }

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        await prepare()
        return try await TaktOfficePitchWriter().writePitch(for: brief)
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
        for meeting in store.meetings where !meeting.isUnfinished && meeting.interpretation == nil && !meeting.lines.isEmpty {
            var interpreted = meeting
            interpreted.interpretation = interpret(
                meeting: meeting,
                knowledge: store.knowledge,
                yourName: name
            )
            store.updateInterpretation(interpreted)
        }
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
}

/// Pitch writer that always runs. It reads each slide, then writes a spoken
/// hook, proof, and handoff from that slide text.
struct TaktOfficePitchWriter: TaktPitchWriterEngine {
    var analyzed = TaktAnalyzedPitchWriter()

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        try await analyzed.writePitch(for: brief)
    }
}

/// Meeting interpreter that always runs. Cited notes stay rooted in the
/// transcript. The summary then names what you own, what is still open,
/// and a follow-up copied from those cited lines.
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
        var interpretation = rooted.interpret(meeting: meeting, knowledge: knowledge)
        let name = (yourName ?? TaktUserSettings.displayName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var working = meeting
        working.interpretation = interpretation
        let tasks = TaktAssignedTaskFinder.tasks(in: working, yourName: name)
        var extra: [String] = []
        if !tasks.isEmpty {
            extra.append(contentsOf: tasks.map { task in
                if let due = TaktOfficeReasoner.duePhrase(in: task.text) {
                    return "Assigned to \(name): \(task.text) (\(due))"
                }
                return "Assigned to \(name): \(task.text)"
            })
        }
        if let followUp = TaktOfficeReasoner.followUp(for: working, yourName: name) {
            extra.append(followUp)
        }
        if let prep = TaktOfficeReasoner.meetingPrep(from: working, yourName: name) {
            extra.append(prep)
        }
        guard !extra.isEmpty else { return interpretation }
        interpretation.summary = ([interpretation.summary] + extra).joined(separator: "\n")
        return interpretation
    }

    func interpret(request: TaktMeetingInterpretationRequest) async throws -> TaktMeetingModelOutput {
        TaktMeetingModelOutput(
            interpretation: interpret(meeting: request.meeting, knowledge: request.knowledge)
        )
    }
}

/// Composer that always uses Takt's office model.
enum TaktOfficeComposer {
    static func composeDeck(for brief: TaktPitchBrief) async throws -> TaktPitchDeck {
        try await TaktPitchDeckComposer(writer: TaktOfficePitchWriter()).composeDeck(for: brief)
    }
}
