import Foundation

/// Durable flag that a meeting was listening when the process died.
struct TaktLiveListenSnapshot: Codable, Equatable, Sendable {
    var meetingID: UUID
    var listeningActive: Bool
    var userStopped: Bool
    var source: TaktListenSource
    var lastHeartbeatAt: Date
    var lastScenePhase: TaktPersistedScenePhase
    var interruptionPaused: Bool
}

/// On-device live-listen snapshot. Nothing here is uploaded.
@MainActor
final class TaktLiveListenStore {
    static let shared = TaktLiveListenStore()

    private let url: URL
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

    init(directory: URL? = nil) {
        let root = directory ?? Self.defaultDirectory()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        url = root.appendingPathComponent("live-listen.json")
    }

    func save(_ snapshot: TaktLiveListenSnapshot) {
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func load() -> TaktLiveListenSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(TaktLiveListenSnapshot.self, from: data) else {
            return nil
        }
        return snapshot
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TaktMeetings", isDirectory: true)
    }
}
