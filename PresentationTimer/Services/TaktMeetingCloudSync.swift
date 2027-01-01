import Foundation

/// Optional meeting sync. Off until the person turns it on. Local files stay the default store.
@MainActor
final class TaktMeetingCloudSync: ObservableObject {
    static let shared = TaktMeetingCloudSync()

    @Published private(set) var statusLabel = "Off"
    @Published private(set) var lastError: String?

    private let enabledKey = TaktUserSettings.cloudSyncEnabledKey

    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    func refreshStatus() async {
        guard isEnabled else {
            statusLabel = "Off"
            return
        }
        guard let token = TaktCloudAuth.sessionToken else {
            statusLabel = "Needs Sign in with Apple"
            return
        }
        do {
            let account = try await TaktCloudAPI.account(token: token)
            statusLabel = account.cloudSyncEnabled ? "On" : "Off"
        } catch {
            statusLabel = "Unavailable"
            lastError = describe(error)
        }
    }

    func setEnabled(_ enabled: Bool, store: TaktMeetingStore) async {
        lastError = nil
        if !enabled {
            UserDefaults.standard.set(false, forKey: enabledKey)
            if let token = TaktCloudAuth.sessionToken {
                _ = try? await TaktCloudAPI.setCloudSync(token: token, enabled: false)
            }
            statusLabel = "Off"
            return
        }

        do {
            if TaktCloudAuth.sessionToken == nil {
                let coordinator = TaktAppleSignInCoordinator()
                let apple = try await coordinator.signIn()
                _ = try await TaktCloudAuth.completeSignIn(identityToken: apple.token, nonce: apple.nonce)
            }
            guard let token = TaktCloudAuth.sessionToken else {
                throw TaktCloudAPI.APIError.unauthorized
            }
            _ = try await TaktCloudAPI.setCloudSync(token: token, enabled: true)
            UserDefaults.standard.set(true, forKey: enabledKey)
            statusLabel = "On"
            await syncAll(store: store)
        } catch {
            UserDefaults.standard.set(false, forKey: enabledKey)
            statusLabel = "Off"
            lastError = describe(error)
        }
    }

    func syncMeeting(_ meeting: TaktMeetingRecord, audioURL: URL?) async {
        guard isEnabled, meeting.endedAt != nil, let token = TaktCloudAuth.sessionToken else { return }
        do {
            try await TaktCloudAPI.upsertMeeting(token: token, meeting: meeting)
            if let audioURL {
                try await TaktCloudAPI.uploadAudio(token: token, meetingID: meeting.id, fileURL: audioURL)
            }
            lastError = nil
        } catch TaktCloudAPI.APIError.audioStoreUnavailable {
            lastError = "Meeting notes synced. Audio storage is not available yet."
        } catch {
            lastError = describe(error)
        }
    }

    func deleteRemote(meetingID: UUID) async {
        guard isEnabled, let token = TaktCloudAuth.sessionToken else { return }
        try? await TaktCloudAPI.deleteMeeting(token: token, meetingID: meetingID)
    }

    func syncAll(store: TaktMeetingStore) async {
        for meeting in store.meetings where meeting.endedAt != nil {
            await syncMeeting(meeting, audioURL: store.audioURL(for: meeting))
        }
    }

    private func describe(_ error: Error) -> String {
        if let api = error as? TaktCloudAPI.APIError {
            switch api {
            case .unauthorized:
                return "Sign in with Apple again to keep cloud sync on."
            case .cloudSyncOff:
                return "Cloud sync is off."
            case .audioStoreUnavailable:
                return "Audio storage is not available yet."
            case .meetingStoreUnavailable:
                return "The meeting store is unavailable."
            case .authUnavailable:
                return "Cloud sign-in is unavailable."
            case .http(_, let code):
                return "Cloud sync failed (\(code))."
            case .invalidResponse:
                return "Cloud sync returned an unexpected response."
            }
        }
        return "Sign in with Apple needs a paid Apple Developer team before cloud sync can start."
    }
}
