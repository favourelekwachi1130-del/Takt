import Foundation
import Speech

/// User-facing listening engine. Enhanced is the local path. Apple on-device
/// is the shuttle when the local models cannot load.
enum TaktSpeechEngineKind: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case fluidAudio
    case whisperKit
    case appleOnDevice

    var id: String { rawValue }

    /// Settings shows one local choice and Apple on-device. Older Enhanced and
    /// Alternate picks map onto Enhanced.
    static let pickerCases: [TaktSpeechEngineKind] = [.automatic, .appleOnDevice]

    var pickerValue: TaktSpeechEngineKind {
        switch self {
        case .automatic, .fluidAudio, .whisperKit:
            return .automatic
        case .appleOnDevice:
            return .appleOnDevice
        }
    }

    var displayName: String {
        switch self {
        case .automatic, .fluidAudio, .whisperKit:
            return "Enhanced"
        case .appleOnDevice:
            return "Apple on-device"
        }
    }

    var settingsFooter: String {
        switch self {
        case .automatic, .fluidAudio, .whisperKit:
            return "Enhanced listening stays on this iPhone. If a local model cannot load, Takt uses Apple on-device speech. First use may download model weights. Meeting audio never leaves this iPhone."
        case .appleOnDevice:
            return "Apple's on-device speech recognizer. Meeting audio stays on this iPhone."
        }
    }
}

/// User-visible listening copy. SDK and model brand names stay out of Settings,
/// alerts, and status. Required attribution lives in Legal / Acknowledgements.
enum TaktUserFacingSpeechCopy {
    static let brandTokens = [
        "WhisperKit",
        "FluidAudio",
        "Parakeet",
        "Argmax",
        "NVIDIA",
        "OpenAI",
        "Whisper",
        "FluidInference",
        "moondream",
        "SpeakerKit",
        "Pyannote",
        "pyannote"
    ]

    static func containsBrandName(_ text: String) -> Bool {
        brandTokens.contains { text.localizedCaseInsensitiveContains($0) }
    }

    static func sanitized(_ text: String, fallback: String) -> String {
        containsBrandName(text) ? fallback : text
    }
}

/// Snapshot used by engine selection. Tests inject this; production fills it
/// from package availability and Apple's on-device recognizer.
struct TaktSpeechEngineAvailability: Equatable, Sendable {
    var fluidAudioLinked: Bool
    var whisperKitLinked: Bool
    var appleOnDeviceAvailable: Bool

    static func current(locale: Locale = .current) -> TaktSpeechEngineAvailability {
        TaktSpeechEngineAvailability(
            fluidAudioLinked: TaktSpeechEngineLinkage.fluidAudio,
            whisperKitLinked: TaktSpeechEngineLinkage.whisperKit,
            appleOnDeviceAvailable: TaktAppleOnDeviceSpeech.isAvailable(locale: locale)
        )
    }
}

enum TaktSpeechEngineLinkage {
    static var fluidAudio: Bool {
        #if canImport(FluidAudio)
        true
        #else
        false
        #endif
    }

    static var whisperKit: Bool {
        #if canImport(WhisperKit)
        true
        #else
        false
        #endif
    }
}

enum TaktAppleOnDeviceSpeech {
    static func isAvailable(locale: Locale = .current) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            return false
        }
        return recognizer.supportsOnDeviceRecognition
    }
}

/// Pure engine order. No I/O. Fallback never includes a cloud recognizer.
enum TaktSpeechEngineSelector {
    /// Candidate engines in try-order for `preference`. Automatic and explicit
    /// local picks still end with Apple on-device so a missing model download
    /// does not strand listening.
    static func candidateOrder(for preference: TaktSpeechEngineKind) -> [TaktSpeechEngineKind] {
        switch preference.pickerValue {
        case .automatic, .fluidAudio, .whisperKit:
            return [.whisperKit, .fluidAudio, .appleOnDevice]
        case .appleOnDevice:
            return [.appleOnDevice]
        }
    }

    /// Engines that can even be attempted given linkage and Apple availability.
    /// Model download success is decided later, at listen time.
    static func linkedCandidates(
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability
    ) -> [TaktSpeechEngineKind] {
        candidateOrder(for: preference).filter { kind in
            switch kind {
            case .automatic:
                return false
            case .fluidAudio:
                return availability.fluidAudioLinked
            case .whisperKit:
                return availability.whisperKitLinked
            case .appleOnDevice:
                return availability.appleOnDeviceAvailable
            }
        }
    }

    /// First linked engine, or `nil` when every local path is unavailable.
    static func preferredLinkedEngine(
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability
    ) -> TaktSpeechEngineKind? {
        linkedCandidates(preference: preference, availability: availability).first
    }

    /// After a local model fails to load, remaining engines to try.
    static func fallbacks(
        after failed: TaktSpeechEngineKind,
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability
    ) -> [TaktSpeechEngineKind] {
        let linked = linkedCandidates(preference: preference, availability: availability)
        guard let index = linked.firstIndex(of: failed) else { return linked }
        return Array(linked.suffix(from: linked.index(after: index)))
    }
}

/// User-visible listen status while a local model downloads or falls back.
enum TaktListenStatusRelay {
    private static let lock = NSLock()
    private static var handler: (@Sendable (String) -> Void)?

    static func setHandler(_ next: (@Sendable (String) -> Void)?) {
        lock.lock()
        handler = next
        lock.unlock()
    }

    static func post(_ message: String) {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?(message)
    }
}

enum TaktSpeechEnginePreference {
    static var current: TaktSpeechEngineKind {
        get {
            let raw = UserDefaults.standard.string(forKey: TaktUserSettings.speechEngineKey)
            return (TaktSpeechEngineKind(rawValue: raw ?? "") ?? .automatic).pickerValue
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: TaktUserSettings.speechEngineKey)
        }
    }
}
