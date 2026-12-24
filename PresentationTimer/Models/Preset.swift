import Foundation

/// A single timed segment (e.g. one slide or section).
struct Segment: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: UUID
    var title: String
    /// Duration in seconds; must be positive.
    var durationSeconds: TimeInterval
    /// Optional one-line cue for the speaker (shown on the live timer).
    var speakerNote: String
    /// Coverage targets for the vocal coach. Empty on plans saved before this field existed.
    var talkingPoints: [String]

    init(
        id: UUID = UUID(),
        title: String,
        durationSeconds: TimeInterval,
        speakerNote: String = "",
        talkingPoints: [String] = []
    ) {
        self.id = id
        self.title = title
        self.durationSeconds = durationSeconds
        self.speakerNote = speakerNote
        self.talkingPoints = talkingPoints
    }

    enum CodingKeys: String, CodingKey {
        case id, title, durationSeconds, speakerNote, talkingPoints
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        durationSeconds = try c.decode(TimeInterval.self, forKey: .durationSeconds)
        speakerNote = try c.decodeIfPresent(String.self, forKey: .speakerNote) ?? ""
        talkingPoints = try c.decodeIfPresent([String].self, forKey: .talkingPoints) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(durationSeconds, forKey: .durationSeconds)
        try c.encode(speakerNote, forKey: .speakerNote)
        try c.encode(talkingPoints, forKey: .talkingPoints)
    }
}

/// Named preset containing an ordered list of segments.
struct Preset: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var segments: [Segment]
    var createdAt: Date
    /// Legacy field kept for JSON compatibility. Live sessions use cue timing from **Settings**.
    var firstCueFraction: Double

    init(
        id: UUID = UUID(),
        name: String,
        segments: [Segment],
        createdAt: Date = .now,
        firstCueFraction: Double = 0.75
    ) {
        self.id = id
        self.name = name
        self.segments = segments
        self.createdAt = createdAt
        self.firstCueFraction = min(0.95, max(0.1, firstCueFraction))
    }

    enum CodingKeys: String, CodingKey {
        case id, name, segments, createdAt, firstCueFraction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        segments = try c.decode([Segment].self, forKey: .segments)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        let raw = try c.decodeIfPresent(Double.self, forKey: .firstCueFraction) ?? 0.75
        firstCueFraction = min(0.95, max(0.1, raw))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(segments, forKey: .segments)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(firstCueFraction, forKey: .firstCueFraction)
    }
}

extension Preset {
    static let empty = Preset(name: "New preset", segments: [])

    /// Planned length of every segment.
    var plannedDuration: TimeInterval {
        segments.reduce(0) { $0 + $1.durationSeconds }
    }

    /// First-launch talk: one minute, three segments, startable immediately.
    static let sample = Preset(
        name: "One minute",
        segments: [
            Segment(
                title: "Opening",
                durationSeconds: 20,
                speakerNote: "Name the room. Say why you are here."
            ),
            Segment(
                title: "The point",
                durationSeconds: 25,
                speakerNote: "One idea. Then stop talking about it."
            ),
            Segment(
                title: "Close",
                durationSeconds: 15,
                speakerNote: "Land the line. Leave the silence."
            )
        ],
        firstCueFraction: 0.75
    )
}

