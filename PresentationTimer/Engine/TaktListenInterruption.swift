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
}

/// Pure interruption policy. Tests do not need a live audio session.
enum TaktListenInterruptionPolicy {
    enum Kind: Equatable, Sendable {
        case began
        case ended
    }

    /// Maps a system interruption to a halt. Resume is never silent: the user
    /// interprets the saved recording or starts a new listen.
    static func haltReason(
        kind: Kind,
        source: TaktListenSource,
        magSafeConnected: Bool,
        hasAudioInput: Bool
    ) -> TaktListenHaltReason? {
        switch kind {
        case .began:
            return .audioInterrupted
        case .ended:
            if source == .magSafeListener, !magSafeConnected {
                return .magSafeDisconnected
            }
            if !hasAudioInput {
                return .noAudioInput
            }
            return .audioInterrupted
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

    static func routeChangeHalt(
        source: TaktListenSource,
        magSafeConnected: Bool,
        hasAudioInput: Bool
    ) -> TaktListenHaltReason? {
        if let magSafe = magSafeRouteHalt(source: source, magSafeConnected: magSafeConnected) {
            return magSafe
        }
        if !hasAudioInput {
            return .noAudioInput
        }
        return nil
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
