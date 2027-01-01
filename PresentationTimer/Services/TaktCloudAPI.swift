import Foundation

/// HTTPS client for the Takt app API. Local meeting files remain the working store.
enum TaktCloudAPI {
    static let baseURL = URL(string: "https://api.takt-it.com")!

    struct Account: Codable, Equatable {
        var id: String
        var cloudSyncEnabled: Bool
    }

    struct Session: Codable, Equatable {
        var token: String
        var expiresAt: Double
        var user: Account
    }

    enum APIError: Error, Equatable {
        case unauthorized
        case cloudSyncOff
        case audioStoreUnavailable
        case meetingStoreUnavailable
        case authUnavailable
        case http(Int, String)
        case invalidResponse
    }

    static func health() async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(from: baseURL.appending(path: "v1/health"))
        try throwIfNeeded(response, data: data)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    static func signInWithApple(identityToken: String, nonce: String) async throws -> Session {
        try await send(
            path: "v1/auth/apple",
            method: "POST",
            token: nil,
            body: ["identityToken": identityToken, "nonce": nonce]
        )
    }

    static func account(token: String) async throws -> Account {
        struct Envelope: Codable { var user: Account }
        let envelope: Envelope = try await send(path: "v1/account", method: "GET", token: token, body: Optional<[String: String]>.none)
        return envelope.user
    }

    static func setCloudSync(token: String, enabled: Bool) async throws -> Account {
        struct Envelope: Codable { var user: Account }
        let envelope: Envelope = try await send(
            path: "v1/account/sync",
            method: "PUT",
            token: token,
            body: ["cloudSyncEnabled": enabled]
        )
        return envelope.user
    }

    static func upsertMeeting(token: String, meeting: TaktMeetingRecord) async throws {
        let payload = TaktCloudMeetingPayload(meeting: meeting)
        let _: EmptyOK = try await send(
            path: "v1/meetings/\(meeting.id.uuidString)",
            method: "PUT",
            token: token,
            body: payload
        )
    }

    static func uploadAudio(token: String, meetingID: UUID, fileURL: URL) async throws {
        var request = URLRequest(url: baseURL.appending(path: "v1/meetings/\(meetingID.uuidString)/audio"))
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("audio/x-caf", forHTTPHeaderField: "Content-Type")
        let data = try Data(contentsOf: fileURL)
        let (responseData, response) = try await URLSession.shared.upload(for: request, from: data)
        try throwIfNeeded(response, data: responseData)
    }

    static func deleteMeeting(token: String, meetingID: UUID) async throws {
        let _: EmptyOK = try await send(
            path: "v1/meetings/\(meetingID.uuidString)",
            method: "DELETE",
            token: token,
            body: Optional<[String: String]>.none
        )
    }

    private struct EmptyOK: Codable {
        var ok: Bool?
    }

    private static func send<Body: Encodable, ResponseBody: Decodable>(
        path: String,
        method: String,
        token: String?,
        body: Body?
    ) async throws -> ResponseBody {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder.taktCloud.encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(response, data: data)
        if ResponseBody.self == EmptyOK.self, data.isEmpty {
            return EmptyOK(ok: true) as! ResponseBody
        }
        return try JSONDecoder.taktCloud.decode(ResponseBody.self, from: data)
    }

    private static func throwIfNeeded(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let error = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error ?? "http-\(http.statusCode)"
            switch error {
            case "unauthorized", "expired": throw APIError.unauthorized
            case "cloud-sync-off": throw APIError.cloudSyncOff
            case "audio-store-unavailable": throw APIError.audioStoreUnavailable
            case "meeting-store-unavailable": throw APIError.meetingStoreUnavailable
            case "auth-unavailable": throw APIError.authUnavailable
            default: throw APIError.http(http.statusCode, error)
            }
        }
    }

    private struct ErrorEnvelope: Codable {
        var error: String
    }
}

private struct TaktCloudMeetingPayload: Encodable {
    var title: String
    var startedAt: Date
    var endedAt: Date?
    var source: String
    var consentGrantedAt: Date?
    var speakerSense: String?
    var interpretation: TaktMeetingInterpretation?
    var soundEvents: [TaktCapturedSound]?
    var speakers: [Speaker]
    var lines: [TaktTranscriptLine]

    struct Speaker: Encodable {
        var speakerIndex: Int
        var displayName: String?
    }

    init(meeting: TaktMeetingRecord) {
        title = meeting.title
        startedAt = meeting.startedAt
        endedAt = meeting.endedAt
        source = meeting.source.rawValue
        consentGrantedAt = meeting.consentGrantedAt
        speakerSense = meeting.speakerSense?.rawValue
        interpretation = meeting.interpretation
        soundEvents = meeting.soundEvents
        lines = meeting.lines
        var names: [Int: String] = [:]
        for line in meeting.lines {
            guard let index = line.speakerIndex else { continue }
            if names[index] == nil {
                names[index] = line.speakerLabel ?? ""
            } else if names[index]?.isEmpty == true, let label = line.speakerLabel {
                names[index] = label
            }
        }
        speakers = names.keys.sorted().map { index in
            let name = names[index] ?? ""
            return Speaker(speakerIndex: index, displayName: name.isEmpty ? nil : name)
        }
    }
}

private extension JSONEncoder {
    static let taktCloud: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

private extension JSONDecoder {
    static let taktCloud: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
