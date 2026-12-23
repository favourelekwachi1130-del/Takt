import AppIntents
import Foundation

/// Pause and resume from the Dynamic Island or lock screen Live Activity.
/// Darwin notifications cross the widget/app boundary without an App Group,
/// which personal-team Debug builds cannot provision.
enum TaktLiveSessionCommand {
    static let pauseNotification = Notification.Name("takt.live.pause")
    static let resumeNotification = Notification.Name("takt.live.resume")

    private static let pauseDarwin = "com.presentationtimer.takt.pause" as CFString
    private static let resumeDarwin = "com.presentationtimer.takt.resume" as CFString

    static func postPause() {
        post(darwin: pauseDarwin, local: pauseNotification)
    }

    static func postResume() {
        post(darwin: resumeDarwin, local: resumeNotification)
    }

    static func startObserving() {
        TaktLiveSessionCommandObserver.shared.start()
    }

    private static func post(darwin: CFString, local: Notification.Name) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(darwin),
            nil,
            nil,
            true
        )
        NotificationCenter.default.post(name: local, object: nil)
    }

    fileprivate static func handleDarwinPause() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: pauseNotification, object: nil)
        }
    }

    fileprivate static func handleDarwinResume() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: resumeNotification, object: nil)
        }
    }
}

private final class TaktLiveSessionCommandObserver {
    static let shared = TaktLiveSessionCommandObserver()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            nil,
            { _, _, _, _, _ in
                TaktLiveSessionCommand.handleDarwinPause()
            },
            "com.presentationtimer.takt.pause" as CFString,
            nil,
            .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            center,
            nil,
            { _, _, _, _, _ in
                TaktLiveSessionCommand.handleDarwinResume()
            },
            "com.presentationtimer.takt.resume" as CFString,
            nil,
            .deliverImmediately
        )
    }
}

struct TaktPauseTalkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pause talk"
    static var description = IntentDescription("Pauses the live Takt talk.")
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        TaktLiveSessionCommand.postPause()
        return .result()
    }
}

struct TaktResumeTalkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Resume talk"
    static var description = IntentDescription("Resumes the paused Takt talk.")
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        TaktLiveSessionCommand.postResume()
        return .result()
    }
}
