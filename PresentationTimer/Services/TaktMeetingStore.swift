import Foundation

/// On-device meeting archive and learned knowledge. Nothing here is uploaded.
@MainActor
final class TaktMeetingStore: ObservableObject {
    @Published private(set) var meetings: [TaktMeetingRecord] = []
    @Published private(set) var knowledge: [TaktKnowledgeCard] = []

    private let meetingsURL: URL
    private let knowledgeURL: URL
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
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        meetingsURL = root.appendingPathComponent("meetings.json")
        knowledgeURL = root.appendingPathComponent("knowledge.json")
        load()
    }

    func upsert(_ meeting: TaktMeetingRecord) {
        if let index = meetings.firstIndex(where: { $0.id == meeting.id }) {
            meetings[index] = meeting
        } else {
            meetings.insert(meeting, at: 0)
        }
        saveMeetings()
    }

    func learn(from meeting: TaktMeetingRecord, interpretation: TaktMeetingInterpretation) {
        let learned = TaktKnowledgeLearner.cards(from: meeting, interpretation: interpretation)
        knowledge = TaktKnowledgeLearner.merge(existing: knowledge, learned: learned)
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
