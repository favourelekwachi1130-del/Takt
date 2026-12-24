import Foundation

/// On-device meeting archive, audio, and learned knowledge. Nothing here is uploaded.
@MainActor
final class TaktMeetingStore: ObservableObject {
    @Published private(set) var meetings: [TaktMeetingRecord] = []
    @Published private(set) var knowledge: [TaktKnowledgeCard] = []

    let directory: URL
    private let meetingsURL: URL
    private let knowledgeURL: URL
    private let audioDirectory: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(directory: URL? = nil) {
        let root = directory ?? Self.defaultDirectory()
        self.directory = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        meetingsURL = root.appendingPathComponent("meetings.json")
        knowledgeURL = root.appendingPathComponent("knowledge.json")
        audioDirectory = root.appendingPathComponent("audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        load()
    }

    var unfinishedMeetings: [TaktMeetingRecord] {
        meetings.filter(\.isUnfinished)
    }

    var sortedKnowledge: [TaktKnowledgeCard] {
        TaktKnowledgeLearner.sorted(knowledge)
    }

    func audioURL(for meeting: TaktMeetingRecord) -> URL? {
        guard let name = meeting.audioFileName else { return nil }
        let url = audioDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func makeAudioFileName(for meetingID: UUID) -> String {
        "\(meetingID.uuidString).caf"
    }

    func audioFileURL(named name: String) -> URL {
        audioDirectory.appendingPathComponent(name)
    }

    func upsert(_ meeting: TaktMeetingRecord) {
        if let index = meetings.firstIndex(where: { $0.id == meeting.id }) {
            meetings[index] = meeting
        } else {
            meetings.insert(meeting, at: 0)
        }
        saveMeetings()
    }

    func learn(
        from meeting: TaktMeetingRecord,
        interpretation: TaktMeetingInterpretation,
        proposed: [TaktKnowledgeCard] = []
    ) {
        knowledge.removeAll { $0.meetingID == meeting.id && !$0.userEntered }
        let learned = TaktKnowledgeLearner.groundedCards(from: meeting, interpretation: interpretation)
        let accepted = TaktKnowledgeLearner.acceptedProposals(proposed, meeting: meeting, existing: knowledge)
        knowledge = TaktKnowledgeLearner.merge(existing: knowledge, learned: learned + accepted)
        saveKnowledge()
    }

    func updateInterpretation(_ meeting: TaktMeetingRecord) {
        upsert(meeting)
        if let interpretation = meeting.interpretation {
            learn(from: meeting, interpretation: interpretation)
        }
    }

    func deleteMeeting(id: UUID) {
        if let meeting = meetings.first(where: { $0.id == id }), let name = meeting.audioFileName {
            try? FileManager.default.removeItem(at: audioFileURL(named: name))
        }
        meetings.removeAll { $0.id == id }
        knowledge.removeAll { $0.meetingID == id && !$0.userEntered }
        saveMeetings()
        saveKnowledge()
    }

    func upsertKnowledge(_ card: TaktKnowledgeCard) {
        if let index = knowledge.firstIndex(where: { $0.id == card.id }) {
            knowledge[index] = card
        } else {
            knowledge.append(card)
        }
        saveKnowledge()
    }

    func deleteKnowledge(id: UUID) {
        knowledge.removeAll { $0.id == id }
        saveKnowledge()
    }

    private func load() {
        if let data = try? Data(contentsOf: meetingsURL),
           let decoded = try? decoder.decode([TaktMeetingRecord].self, from: data) {
            meetings = decoded
        }
        if let data = try? Data(contentsOf: knowledgeURL),
           let decoded = try? decoder.decode([TaktKnowledgeCard].self, from: data) {
            knowledge = decoded
        }
    }

    private func saveMeetings() {
        guard let data = try? encoder.encode(meetings) else { return }
        try? data.write(to: meetingsURL, options: .atomic)
    }

    private func saveKnowledge() {
        guard let data = try? encoder.encode(knowledge) else { return }
        try? data.write(to: knowledgeURL, options: .atomic)
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TaktMeetings", isDirectory: true)
    }
}
