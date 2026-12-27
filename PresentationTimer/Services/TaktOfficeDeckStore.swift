import Combine
import Foundation

/// Original slide text kept after a pitch is composed. The generated preset is
/// not a substitute: coach notes and time targets must not re-enter the office index.
struct TaktOfficeDeckRecord: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var sourceName: String
    var slides: [TaktAnalyzedSlide]
    var savedAt: Date
}

/// On-device archive of analyzed decks. Files use the same Data Protection as meetings.
@MainActor
final class TaktOfficeDeckStore: ObservableObject {
    static let shared = TaktOfficeDeckStore()

    @Published private(set) var decks: [TaktOfficeDeckRecord] = []

    private let fileURL: URL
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
        TaktMeetingFileProtection.prepareDirectory(root)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var protectedRoot = root
        try? protectedRoot.setResourceValues(values)
        fileURL = root.appendingPathComponent("decks.json")
        load()
        TaktMeetingFileProtection.applyExistingMetadataProtection(at: fileURL)
    }

    func save(presetID: UUID, presentation: TaktAnalyzedPresentation) {
        let record = TaktOfficeDeckRecord(
            id: presetID,
            sourceName: presentation.sourceName,
            slides: presentation.slides,
            savedAt: Date()
        )
        if let index = decks.firstIndex(where: { $0.id == presetID }) {
            decks[index] = record
        } else {
            decks.append(record)
        }
        persist()
    }

    func presentation(for presetID: UUID) -> TaktAnalyzedPresentation? {
        guard let record = decks.first(where: { $0.id == presetID }) else { return nil }
        return TaktAnalyzedPresentation(sourceName: record.sourceName, slides: record.slides)
    }

    func indexedSlides() -> [(presetID: UUID, slides: [TaktPitchSlide])] {
        decks.map { record in
            (
                record.id,
                record.slides.map { TaktPitchSlide(index: $0.index, title: $0.title, text: $0.text) }
            )
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([TaktOfficeDeckRecord].self, from: data) else {
            return
        }
        decks = decoded
    }

    private func persist() {
        guard let data = try? encoder.encode(decks) else { return }
        TaktMeetingFileProtection.writeMetadata(data, to: fileURL)
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TaktOffice", isDirectory: true)
    }
}
