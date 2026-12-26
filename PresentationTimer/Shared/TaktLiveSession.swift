import CoreGraphics
import Foundation

extension Notification.Name {
    /// Posted when a Live Activity tap should land on the running talk or meeting.
    static let taktOpenLiveSession = Notification.Name("takt.openLiveSession")
}

/// Deep links from the Dynamic Island and Lock Screen Live Activity into the live session.
public enum TaktLiveSessionDestination: String, Sendable, Equatable {
    case talk
    case meeting
}

/// In-process stash so a Live Activity tap that arrives during launch still opens the session.
public enum TaktPendingLiveSession {
    public static var destination: TaktLiveSessionDestination?

    public static func set(_ destination: TaktLiveSessionDestination) {
        self.destination = destination
    }

    public static func consume() -> TaktLiveSessionDestination? {
        defer { destination = nil }
        return destination
    }
}

public enum TaktLiveSessionURL {
    public static let scheme = "takt"
    public static let host = "live"

    public static var talk: URL { URL(string: "takt://live/talk")! }
    public static var meeting: URL { URL(string: "takt://live/meeting")! }

    public static func url(for destination: TaktLiveSessionDestination) -> URL {
        switch destination {
        case .talk: return talk
        case .meeting: return meeting
        }
    }

    public static func destination(from url: URL) -> TaktLiveSessionDestination? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        guard url.host?.lowercased() == host else { return nil }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return TaktLiveSessionDestination(rawValue: path)
    }
}

/// Optical sizes and conversion timing for the Island mark.
/// Live Activities cap animation at two seconds; this conversion stays well inside that.
public enum TaktIslandCraft {
    /// Compact leading slot is 36.67 pt tall. 22 pt keeps the three-bar mark present without crowding the camera.
    public static let compactMarkSize: CGFloat = 22
    /// Minimal / detached Island. Fits the 28 pt limited-width circle with a quiet margin.
    public static let minimalMarkSize: CGFloat = 20
    public static let limitedMarkSize: CGFloat = 18
    /// Duo’s vertical Island cannot grow sideways. A 44 pt timer clips the leading minute.
    public static let compactTimerWidth: CGFloat = 44
    public static let meetingTimerWidth: CGFloat = 52
    public static let limitedTimerWidth: CGFloat = 30
    public static let expandedMarkSize: CGFloat = 22
    public static let lockMarkSize: CGFloat = 28

    /// Hold the mark through the Island expand, then convert. Shorter than a beat; longer than a flash.
    public static let conversionHoldMilliseconds: Int = 140
    public static let conversionDuration: TimeInterval = 0.38
    /// Subtle scale so the mark settles into the microphone instead of popping.
    public static let conversionScale: CGFloat = 0.88

    public static var conversionTotalDuration: TimeInterval {
        TimeInterval(conversionHoldMilliseconds) / 1_000 + conversionDuration
    }
}
