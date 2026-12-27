import Combine
import Foundation

/// Takt's on-device office model. It reads presentations, writes pitches,
/// interprets meetings, and finds tasks assigned to your name. It runs on
/// this iPhone on every supported OS. Apple's Foundation Model is not required.
@MainActor
final class TaktOfficeModel: ObservableObject {
    static let shared = TaktOfficeModel()

    enum Status: String, Equatable {
        case idle
        case preparing
        case ready
    }

    @Published private(set) var status: Status = .idle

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
}

/// Pitch writer that always runs. It writes from the slide text the analyzer
/// extracted, then fills any empty slide from the talk brief.
struct TaktOfficePitchWriter: TaktPitchWriterEngine {
    var analyzed = TaktAnalyzedPitchWriter()

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        try await analyzed.writePitch(for: brief)
    }
}

/// Meeting interpreter that always runs. Cited notes stay rooted in the
/// transcript. When your name is set, the summary also lists tasks assigned
/// to that name.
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
        let tasks = TaktAssignedTaskFinder.tasks(in: meeting, yourName: name)
        guard !tasks.isEmpty else { return interpretation }
        let lines = tasks.map { "Assigned to \(name): \($0.text)" }
        interpretation.summary = ([interpretation.summary] + lines).joined(separator: "\n")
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
