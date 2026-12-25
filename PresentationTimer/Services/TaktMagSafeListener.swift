import AVFoundation
import Foundation

/// Hardware contract for the MagSafe listener. The accessory is a named audio input
/// whose port name contains both "Takt" and a listener/MagSafe token. Until that
/// input is present, the MagSafe path stays unavailable — the phone mic is never
/// treated as the hardware.
struct TaktMagSafeListenerStatus: Equatable, Sendable {
    var connected: Bool
    var inputName: String?
}

enum TaktMagSafeListener {
    /// Looks at current audio inputs for the Takt MagSafe listener.
    static func status(session: AVAudioSession = .sharedInstance()) -> TaktMagSafeListenerStatus {
        let inputs = session.availableInputs ?? []
        if let match = inputs.first(where: { isListenerPort($0) }) {
            return TaktMagSafeListenerStatus(connected: true, inputName: match.portName)
        }
        if let current = session.currentRoute.inputs.first(where: { isListenerPort($0) }) {
            return TaktMagSafeListenerStatus(connected: true, inputName: current.portName)
        }
        return TaktMagSafeListenerStatus(connected: false, inputName: nil)
    }

    /// True only when the current route input is the Takt listener. A connected
    /// accessory that is not the active input is not enough to resume MagSafe capture.
    static func listenerIsCurrentInput(session: AVAudioSession = .sharedInstance()) -> Bool {
        session.currentRoute.inputs.contains(where: { isListenerPort($0) })
    }

    /// Prefer the MagSafe input when the user chose that source and it is connected.
    /// Call after the audio session is active so the category change cannot drop it.
    /// Capture stays off unless that accessory is the current input afterwards.
    static func preferListenerInput(session: AVAudioSession = .sharedInstance()) throws {
        guard let port = (session.availableInputs ?? []).first(where: { isListenerPort($0) }) else {
            throw TaktListenError.magSafeListenerUnavailable
        }
        try session.setPreferredInput(port)
        guard listenerIsCurrentInput(session: session) else {
            throw TaktListenError.magSafeListenerUnavailable
        }
    }

    /// Listed hardware is not enough. MagSafe capture requires the current input.
    static func captureAllowed(connected: Bool, isCurrentInput: Bool) -> Bool {
        connected && isCurrentInput
    }

    static func isListenerPort(_ port: AVAudioSessionPortDescription) -> Bool {
        isListenerName(port.portName)
    }

    /// Pure name check so tests do not need a live audio route.
    static func isListenerName(_ portName: String) -> Bool {
        let name = portName.lowercased()
        let takt = name.contains("takt")
        let listener = name.contains("listen") || name.contains("magsafe") || name.contains("mag safe")
        return takt && listener
    }

    /// Honest Check Listener copy. Missing hardware is never described as active.
    static func checkMessage(for status: TaktMagSafeListenerStatus) -> String {
        if status.connected {
            return "MagSafe listener connected\(status.inputName.map { ": \($0)" } ?? "")."
        }
        return "MagSafe listener is not connected. Attach the Takt listener, or listen with the iPhone microphone. The MagSafe path stays off until that accessory is the microphone."
    }
}

enum TaktListenError: Error, Equatable {
    case consentRequired
    case magSafeListenerUnavailable
    case alreadyListening
}
