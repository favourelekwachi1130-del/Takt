import Foundation
import Speech

/// User-facing listening engine. Enhanced is the local path. Apple on-device
/// is the shuttle when the local models cannot load.
enum TaktSpeechEngineKind: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case fluidAudio
    case whisperKit
    case speechAnalyzer
    case appleOnDevice

    var id: String { rawValue }

    /// Settings shows one local choice and Apple on-device. Older Enhanced and
    /// Alternate picks map onto Enhanced.
    static let pickerCases: [TaktSpeechEngineKind] = [.automatic, .appleOnDevice]

    var pickerValue: TaktSpeechEngineKind {
        switch self {
        case .automatic, .fluidAudio, .whisperKit, .speechAnalyzer:
            return .automatic
        case .appleOnDevice:
            return .appleOnDevice
        }
    }

    var displayName: String {
        switch self {
        case .automatic, .fluidAudio, .whisperKit, .speechAnalyzer:
            return "Enhanced"
        case .appleOnDevice:
            return "Apple on-device"
        }
    }

    var settingsFooter: String {
        switch self {
        case .automatic, .fluidAudio, .whisperKit, .speechAnalyzer:
            return "Enhanced listening stays on this iPhone. If it cannot load, Takt uses the next listening path on this iPhone."
        case .appleOnDevice:
            return "Apple's on-device speech recognizer. Meeting audio stays on this iPhone."
        }
    }

    /// File reread for this engine emits lines with audio start and end.
    var emitsTimedLines: Bool {
        switch self {
        case .automatic:
            return false
        case .whisperKit, .speechAnalyzer, .fluidAudio, .appleOnDevice:
            return true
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
        "pyannote",
        "SpeechAnalyzer",
        "SpeechTranscriber",
        "DictationTranscriber"
    ]

    static func containsBrandName(_ text: String) -> Bool {
        brandTokens.contains { text.localizedCaseInsensitiveContains($0) }
    }

    static func sanitized(_ text: String, fallback: String) -> String {
        containsBrandName(text) ? fallback : text
    }
}

/// One engine's measured stress result. Production ranking reads these when present.
struct TaktSpeechEngineMeasurement: Equatable, Sendable {
    var kind: TaktSpeechEngineKind
    var wordErrorRate: Double
    var timedLineCoverage: Double
    var speakerStability: Double
    var loaded: Bool
}

/// Snapshot used by engine selection. Tests inject this; production fills it
/// from package availability and Apple's on-device recognizer.
struct TaktSpeechEngineAvailability: Equatable, Sendable {
    var fluidAudioLinked: Bool
    var whisperKitLinked: Bool
    var appleOnDeviceAvailable: Bool
    var speechAnalyzerAvailable: Bool
    var osMajorVersion: Int

    init(
        fluidAudioLinked: Bool,
        whisperKitLinked: Bool,
        appleOnDeviceAvailable: Bool,
        speechAnalyzerAvailable: Bool = false,
        osMajorVersion: Int = TaktSpeechEngineAvailability.currentOSMajorVersion
    ) {
        self.fluidAudioLinked = fluidAudioLinked
        self.whisperKitLinked = whisperKitLinked
        self.appleOnDeviceAvailable = appleOnDeviceAvailable
        self.speechAnalyzerAvailable = speechAnalyzerAvailable
        self.osMajorVersion = osMajorVersion
    }

    static var currentOSMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    static func current(locale: Locale = .current) -> TaktSpeechEngineAvailability {
        TaktSpeechEngineAvailability(
            fluidAudioLinked: TaktSpeechEngineLinkage.fluidAudio,
            whisperKitLinked: TaktSpeechEngineLinkage.whisperKit,
            appleOnDeviceAvailable: TaktAppleOnDeviceSpeech.isAvailable(locale: locale),
            speechAnalyzerAvailable: TaktSpeechAnalyzerSupport.isAvailable(locale: locale),
            osMajorVersion: currentOSMajorVersion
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

enum TaktSpeechAnalyzerSupport {
    private static let lock = NSLock()
    private static var localeCoverage: [String: Bool] = [:]

    static func isAvailable(locale: Locale = .current) -> Bool {
        if #available(iOS 26.0, *) {
            lock.lock()
            let cached = localeCoverage[locale.identifier]
            lock.unlock()
            // Until a locale probe finishes, keep the iOS 26 path open.
            // A later probe that finds neither transcriber can run restores Apple.
            return cached ?? true
        }
        return false
    }

    /// Records whether SpeechTranscriber or DictationTranscriber can run for this locale.
    static func refresh(locale: Locale = .current) async {
        guard #available(iOS 26.0, *) else { return }
        let covered = await TaktSpeechAnalyzerSession.canRun(locale: locale)
        lock.lock()
        localeCoverage[locale.identifier] = covered
        lock.unlock()
    }
}

/// Measured scores from the listener stress harness. Empty until a Mac run
/// records them. This type never invents word error rates.
enum TaktSpeechEngineMeasurements {
    private static let lock = NSLock()
    private static var stored: [TaktSpeechEngineMeasurement] = []

    static var recorded: [TaktSpeechEngineMeasurement] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }

    static func loadFromDiskIfPresent() {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Takt", isDirectory: true)
            .appendingPathComponent("engine-measurements.json")
        guard let url, let data = try? Data(contentsOf: url) else { return }
        guard let decoded = try? JSONDecoder().decode([StoredMeasurement].self, from: data) else { return }
        recorded = decoded.compactMap { row in
            guard let kind = TaktSpeechEngineKind(rawValue: row.kind) else { return nil }
            return TaktSpeechEngineMeasurement(
                kind: kind,
                wordErrorRate: row.wordErrorRate,
                timedLineCoverage: row.timedLineCoverage,
                speakerStability: row.speakerStability,
                loaded: row.loaded
            )
        }
    }

    static func record(_ measurements: [TaktSpeechEngineMeasurement]) {
        recorded = measurements
        let rows = measurements.map {
            StoredMeasurement(
                kind: $0.kind.rawValue,
                wordErrorRate: $0.wordErrorRate,
                timedLineCoverage: $0.timedLineCoverage,
                speakerStability: $0.speakerStability,
                loaded: $0.loaded
            )
        }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Takt", isDirectory: true)
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("engine-measurements.json"), options: .atomic)
    }

    private struct StoredMeasurement: Codable {
        var kind: String
        var wordErrorRate: Double
        var timedLineCoverage: Double
        var speakerStability: Double
        var loaded: Bool
    }
}

/// Engines that each won one listening measure. They work together.
/// A weaker word score does not remove an engine that won timing or speakers.
struct TaktSpeechEngineRoles: Equatable, Sendable {
    var words: TaktSpeechEngineKind
    var timing: TaktSpeechEngineKind
    var speakerTiming: TaktSpeechEngineKind

    var uniqueEngines: [TaktSpeechEngineKind] {
        var seen: [TaktSpeechEngineKind] = []
        for kind in [words, timing, speakerTiming] where !seen.contains(kind) {
            seen.append(kind)
        }
        return seen
    }
}

/// Picks the engine for each measure. No single ranking drops the others.
enum TaktSpeechEngineQualityBar {
    static func roles(
        availability: TaktSpeechEngineAvailability,
        measurements: [TaktSpeechEngineMeasurement]
    ) -> TaktSpeechEngineRoles {
        let eligible = TaktSpeechEngineSelector.provisionalOrder(availability: availability)
        let loaded = measurements.filter { $0.loaded && eligible.contains($0.kind) }
        let words = winner(
            loaded,
            eligible: eligible,
            provisional: eligible.first ?? .whisperKit
        ) { lhs, rhs in
            if lhs.wordErrorRate != rhs.wordErrorRate {
                return lhs.wordErrorRate < rhs.wordErrorRate
            }
            return lhs.timedLineCoverage > rhs.timedLineCoverage
        }
        let timingDefault = eligible.contains(.speechAnalyzer) ? TaktSpeechEngineKind.speechAnalyzer : (eligible.first ?? .whisperKit)
        let timing = winner(
            loaded.filter { $0.timedLineCoverage > 0 },
            eligible: eligible,
            provisional: timingDefault
        ) { lhs, rhs in
            if lhs.timedLineCoverage != rhs.timedLineCoverage {
                return lhs.timedLineCoverage > rhs.timedLineCoverage
            }
            return lhs.wordErrorRate < rhs.wordErrorRate
        }
        let speakerTiming = winner(
            loaded,
            eligible: eligible,
            provisional: timing
        ) { lhs, rhs in
            if lhs.speakerStability != rhs.speakerStability {
                return lhs.speakerStability > rhs.speakerStability
            }
            return lhs.timedLineCoverage > rhs.timedLineCoverage
        }
        return TaktSpeechEngineRoles(words: words, timing: timing, speakerTiming: speakerTiming)
    }

    private static func winner(
        _ loaded: [TaktSpeechEngineMeasurement],
        eligible: [TaktSpeechEngineKind],
        provisional: TaktSpeechEngineKind,
        better: (TaktSpeechEngineMeasurement, TaktSpeechEngineMeasurement) -> Bool
    ) -> TaktSpeechEngineKind {
        guard let best = loaded.min(by: better) else { return provisional }
        return eligible.contains(best.kind) ? best.kind : provisional
    }
}

/// Pure engine order. No I/O. Fallback never includes a cloud recognizer.
enum TaktSpeechEngineSelector {
    /// Documented provisional order used until the stress harness records scores.
    /// SpeechAnalyzer is not treated as strongest from published reports.
    static func provisionalOrder(
        availability: TaktSpeechEngineAvailability
    ) -> [TaktSpeechEngineKind] {
        var order: [TaktSpeechEngineKind] = [.whisperKit]
        if availability.osMajorVersion >= 26, availability.speechAnalyzerAvailable {
            order.append(.speechAnalyzer)
        }
        order.append(.fluidAudio)
        if !(availability.osMajorVersion >= 26 && availability.speechAnalyzerAvailable) {
            order.append(.appleOnDevice)
        }
        return order
    }

    /// Live start order. The word-measure engine listens first. Other engines
    /// stay available when that model cannot load. They are not dropped for a
    /// weaker word score, because timing and speakers are separate measures.
    static func candidateOrder(
        for preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability = .current(),
        measurements: [TaktSpeechEngineMeasurement] = TaktSpeechEngineMeasurements.recorded
    ) -> [TaktSpeechEngineKind] {
        switch preference.pickerValue {
        case .automatic, .fluidAudio, .whisperKit, .speechAnalyzer:
            let roles = TaktSpeechEngineQualityBar.roles(
                availability: availability,
                measurements: measurements
            )
            var order = roles.uniqueEngines
            for kind in provisionalOrder(availability: availability) where !order.contains(kind) {
                order.append(kind)
            }
            return order.filter { kind in
                if kind == .appleOnDevice,
                   availability.osMajorVersion >= 26,
                   availability.speechAnalyzerAvailable {
                    return false
                }
                return true
            }
        case .appleOnDevice:
            if availability.osMajorVersion >= 26, availability.speechAnalyzerAvailable {
                return [.speechAnalyzer]
            }
            return [.appleOnDevice]
        }
    }

    /// Engines that can even be attempted given linkage and Apple availability.
    /// Model download success is decided later, at listen time.
    static func linkedCandidates(
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        measurements: [TaktSpeechEngineMeasurement] = TaktSpeechEngineMeasurements.recorded
    ) -> [TaktSpeechEngineKind] {
        candidateOrder(
            for: preference,
            availability: availability,
            measurements: measurements
        ).filter { kind in
            switch kind {
            case .automatic:
                return false
            case .fluidAudio:
                return availability.fluidAudioLinked
            case .whisperKit:
                return availability.whisperKitLinked
            case .speechAnalyzer:
                return availability.speechAnalyzerAvailable
            case .appleOnDevice:
                if availability.osMajorVersion >= 26, availability.speechAnalyzerAvailable {
                    return false
                }
                return availability.appleOnDeviceAvailable
            }
        }
    }

    /// First linked engine, or `nil` when every local path is unavailable.
    static func preferredLinkedEngine(
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        measurements: [TaktSpeechEngineMeasurement] = TaktSpeechEngineMeasurements.recorded
    ) -> TaktSpeechEngineKind? {
        linkedCandidates(
            preference: preference,
            availability: availability,
            measurements: measurements
        ).first
    }

    /// After a local model fails to load, remaining engines to try.
    static func fallbacks(
        after failed: TaktSpeechEngineKind,
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        measurements: [TaktSpeechEngineMeasurement] = TaktSpeechEngineMeasurements.recorded
    ) -> [TaktSpeechEngineKind] {
        let linked = linkedCandidates(
            preference: preference,
            availability: availability,
            measurements: measurements
        )
        guard let index = linked.firstIndex(of: failed) else { return linked }
        return Array(linked.suffix(from: linked.index(after: index)))
    }

    /// Stop-time reread runs every engine that won a measure, plus the engine
    /// that listened. The transcripts are combined. A later engine does not
    /// replace the word engine's text just because it returned words.
    static func rereadOrder(
        listened: TaktSpeechEngineKind?,
        preference: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        measurements: [TaktSpeechEngineMeasurement] = TaktSpeechEngineMeasurements.recorded
    ) -> [TaktSpeechEngineKind] {
        let linked = linkedCandidates(
            preference: preference,
            availability: availability,
            measurements: measurements
        )
        let roles = TaktSpeechEngineQualityBar.roles(
            availability: availability,
            measurements: measurements
        )
        var order = roles.uniqueEngines.filter { linked.contains($0) }
        if let listened, linked.contains(listened), !order.contains(listened) {
            order.insert(listened, at: 0)
        }
        for kind in linked where !order.contains(kind) {
            order.append(kind)
        }
        return order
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
