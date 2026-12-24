import Foundation

/// Why listening stopped. Copy stays plain and never pretends capture continued.
enum TaktListenHaltReason: String, Equatable, Sendable {
    case phoneCall
    case siriOrSystem
    case audioInterrupted
    case magSafeDisconnected
    case noAudioInput
    case mediaServicesReset

    var userMessage: String {
        switch self {
        case .phoneCall:
            return "Listening stopped because of a phone call. The recording so far is saved."
        case .siriOrSystem:
            return "Listening stopped because the iPhone took the microphone. The recording so far is saved."
        case .audioInterrupted:
            return "Listening stopped because audio was interrupted. The recording so far is saved."
        case .magSafeDisconnected:
            return "The MagSafe listener disconnected. Listening stopped so the phone mic is not treated as the hardware."
        case .noAudioInput:
            return "Listening stopped because no microphone input was available. The recording so far is saved."
        case .mediaServicesReset:
            return "Listening stopped because audio restarted on this iPhone. The recording so far is saved."
        }
    }

    var pausedMessage: String {
        switch self {
        case .phoneCall:
            return "Listening paused for the call."
        case .siriOrSystem:
            return "Listening paused because Siri or the iPhone took the microphone."
        case .audioInterrupted:
            return "Listening paused for the call."
        case .magSafeDisconnected:
            return userMessage
        case .noAudioInput:
            return "Listening paused because no microphone input was available."
        case .mediaServicesReset:
            return "Listening paused because audio restarted on this iPhone."
        }
    }
}

/// What to do when the audio session is interrupted or the route changes.
enum TaktListenSessionAction: Equatable, Sendable {
    case none
    case pause(TaktListenHaltReason)
    case resume
    case halt(TaktListenHaltReason)
}

/// Pure interruption policy. Tests do not need a live audio session.
enum TaktListenInterruptionPolicy {
    enum Kind: Equatable, Sendable {
        case began
        case ended
    }

    /// Interruption began pauses the same meeting. Ended resumes when the
    /// original source is still valid. MagSafe never falls back to the phone mic.
    static func interruptionAction(
        kind: Kind,
        source: TaktListenSource,
        magSafeConnected: Bool,
        magSafeIsCurrentInput: Bool,
        hasAudioInput: Bool
    ) -> TaktListenSessionAction {
        switch kind {
        case .began:
            return .pause(.audioInterrupted)
        case .ended:
            if source == .magSafeListener, !(magSafeConnected && magSafeIsCurrentInput) {
                return .halt(.magSafeDisconnected)
            }
            if !hasAudioInput {
                return .halt(.noAudioInput)
            }
            return .resume
        }
    }

    /// Maps a system interruption to a halt. Kept for tests that still inspect
    /// the fail-closed MagSafe path after an interruption ends without a listener.
    static func haltReason(
        kind: Kind,
        source: TaktListenSource,
        magSafeConnected: Bool,
        hasAudioInput: Bool
    ) -> TaktListenHaltReason? {
        switch interruptionAction(
            kind: kind,
            source: source,
            magSafeConnected: magSafeConnected,
            magSafeIsCurrentInput: magSafeConnected,
            hasAudioInput: hasAudioInput
        ) {
        case .halt(let reason):
            return reason
        case .pause(let reason):
            return reason
        case .resume, .none:
            return nil
        }
    }

    /// MagSafe listening stays fail-closed. A missing accessory never becomes the phone mic.
    static func magSafeRouteHalt(
        source: TaktListenSource,
        magSafeConnected: Bool
    ) -> TaktListenHaltReason? {
        guard source == .magSafeListener, !magSafeConnected else { return nil }
        return .magSafeDisconnected
    }

    static func routeChangeAction(
        source: TaktListenSource,
        magSafeConnected: Bool,
        magSafeIsCurrentInput: Bool,
        hasAudioInput: Bool
    ) -> TaktListenSessionAction {
        if source == .magSafeListener, !(magSafeConnected && magSafeIsCurrentInput) {
            return .halt(.magSafeDisconnected)
        }
        if !hasAudioInput {
            return .halt(.noAudioInput)
        }
        return .none
    }

    static func routeChangeHalt(
        source: TaktListenSource,
        magSafeConnected: Bool,
        hasAudioInput: Bool
    ) -> TaktListenHaltReason? {
        switch routeChangeAction(
            source: source,
            magSafeConnected: magSafeConnected,
            magSafeIsCurrentInput: magSafeConnected,
            hasAudioInput: hasAudioInput
        ) {
        case .halt(let reason):
            return reason
        case .pause(let reason):
            return reason
        case .resume, .none:
            return nil
        }
    }
}

/// Drops consumed live samples so an hour-plus capture cannot grow without bound.
/// The opening of the transcript stays on disk; this window is only for live decode.
enum TaktLiveSampleWindow {
    static let maxLiveSeconds: TimeInterval = 90

    static func trim(
        samples: inout [Float],
        cursor: inout Int,
        keepOverlap: Int,
        maxSamples: Int
    ) {
        let overlap = max(0, keepOverlap)
        if cursor > overlap {
            let drop = cursor - overlap
            if drop > 0, drop <= samples.count {
                samples.removeFirst(drop)
                cursor -= drop
            }
        }
        if samples.count > maxSamples {
            let drop = samples.count - maxSamples
            samples.removeFirst(drop)
            cursor = max(0, cursor - drop)
        }
    }
}
