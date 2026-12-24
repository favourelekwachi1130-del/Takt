import Foundation

/// Durable live-talk snapshot so a killed process can restore the running timer.
struct TaktLiveTalkSnapshot: Codable, Equatable, Sendable {
    var preset: Preset
    var runStateRaw: String
    var segmentIndex: Int
    var elapsedInSegment: TimeInterval
    var sampledAt: Date
    var sessionStartedAt: Date?
    var sessionEndedAt: Date?
    var completedSegmentActualElapsed: [TimeInterval]

    var runState: TimerRunState {
        switch runStateRaw {
        case "running": return .running
        case "paused": return .paused
        case "completed": return .completed
        default: return .idle
        }
    }

    static func raw(_ state: TimerRunState) -> String {
        switch state {
        case .idle: return "idle"
        case .running: return "running"
        case .paused: return "paused"
        case .completed: return "completed"
        }
    }
}

/// One finished talk kept on this iPhone so a day's recaps are not lost.
struct TaktTalkRecapRecord: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var presetName: String
    var finishedAt: Date
    var wallSeconds: TimeInterval
    var plannedSeconds: TimeInterval
    var segmentCount: Int
}

/// On-device live talk + recap archive. Nothing here is uploaded.
@MainActor
final class TaktLiveTalkStore: ObservableObject {
    static let shared = TaktLiveTalkStore()

    @Published private(set) var recaps: [TaktTalkRecapRecord] = []

    private let liveURL: URL
    private let recapsURL: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    private let maxRecaps = 40

    init(directory: URL? = nil) {
        let root = directory ?? Self.defaultDirectory()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        liveURL = root.appendingPathComponent("live-talk.json")
        recapsURL = root.appendingPathComponent("talk-recaps.json")
        loadRecaps()
    }

    func saveLive(_ snapshot: TaktLiveTalkSnapshot) {
        guard snapshot.runState != .idle else {
            clearLive()
            return
        }
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: liveURL, options: .atomic)
    }

    func loadLive() -> TaktLiveTalkSnapshot? {
        guard let data = try? Data(contentsOf: liveURL),
              let snapshot = try? decoder.decode(TaktLiveTalkSnapshot.self, from: data) else {
            return nil
        }
        guard snapshot.runState != .idle, !snapshot.preset.segments.isEmpty else { return nil }
        return snapshot
    }

    func clearLive() {
        try? FileManager.default.removeItem(at: liveURL)
    }

    func recordRecap(_ recap: TaktTalkRecapRecord) {
        recaps.removeAll { $0.id == recap.id }
        recaps.insert(recap, at: 0)
        if recaps.count > maxRecaps {
            recaps = Array(recaps.prefix(maxRecaps))
        }
        saveRecaps()
    }

    private func loadRecaps() {
        guard let data = try? Data(contentsOf: recapsURL),
              let decoded = try? decoder.decode([TaktTalkRecapRecord].self, from: data) else {
            recaps = []
            return
        }
        recaps = decoded
    }

    private func saveRecaps() {
        guard let data = try? encoder.encode(recaps) else { return }
        try? data.write(to: recapsURL, options: .atomic)
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TaktTalks", isDirectory: true)
    }
}
