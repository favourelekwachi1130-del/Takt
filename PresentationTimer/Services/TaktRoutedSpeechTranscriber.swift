import Foundation

/// Picks a local listening engine, downloads weights if needed, and falls back
/// without ever sending meeting audio off the device.
final class TaktRoutedSpeechTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let preferenceProvider: @Sendable () -> TaktSpeechEngineKind
    private let availabilityProvider: @Sendable () -> TaktSpeechEngineAvailability
    private let fluidAudio: any TaktSpeechModelPreparing
    private let whisperKit: any TaktSpeechModelPreparing
    private let apple: any TaktSpeechTranscribing
    private let cache = EngineCache()

    init(
        preferenceProvider: @escaping @Sendable () -> TaktSpeechEngineKind = { TaktSpeechEnginePreference.current },
        availabilityProvider: @escaping @Sendable () -> TaktSpeechEngineAvailability = { .current() },
        fluidAudio: any TaktSpeechModelPreparing = TaktFluidAudioTranscriber(),
        whisperKit: any TaktSpeechModelPreparing = TaktWhisperKitTranscriber(),
        apple: any TaktSpeechTranscribing = TaktSpeechTranscriber()
    ) {
        self.preferenceProvider = preferenceProvider
        self.availabilityProvider = availabilityProvider
        self.fluidAudio = fluidAudio
        self.whisperKit = whisperKit
        self.apple = apple
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let engine = try await self.resolveEngine()
                    self.cache.store(engine, preference: self.preferenceProvider())
                    for try await chunk in engine.transcriptStream(
                        preferMagSafeListener: preferMagSafeListener,
                        recordingURL: recordingURL
                    ) {
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                self.requestStop()
            }
        }
    }

    func requestStop() {
        cache.engine?.requestStop()
    }

    func transcribeRecording(at url: URL) async throws -> String {
        let engine = try await resolveEngine()
        return try await engine.transcribeRecording(at: url)
    }

    func transcribeRecordingLines(at url: URL) async throws -> [TaktTranscriptChunk] {
        let engine = try await resolveEngine()
        return try await engine.transcribeRecordingLines(at: url)
    }

    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        let engine = try await resolveEngine()
        return try await engine.transcribeRecordingLines(at: url, progress: progress)
    }

    /// Tries linked engines in preference order. A failed model download moves
    /// to the next local path. If none work, listening fails closed.
    func resolveEngine() async throws -> any TaktSpeechTranscribing {
        if let cached = cache.engine, cache.preference == preferenceProvider() {
            return cached
        }
        let preference = preferenceProvider()
        let availability = availabilityProvider()
        let candidates = TaktSpeechEngineSelector.linkedCandidates(
            preference: preference,
            availability: availability
        )
        guard !candidates.isEmpty else {
            throw TaktTranscriberError.noOnDeviceEngineAvailable
        }

        var lastError: Error?
        var skippedLocal = false
        for candidate in candidates {
            do {
                switch candidate {
                case .automatic:
                    continue
                case .fluidAudio:
                    try await fluidAudio.prepareModels()
                    cache.store(fluidAudio, preference: preference)
                    return fluidAudio
                case .whisperKit:
                    try await whisperKit.prepareModels()
                    cache.store(whisperKit, preference: preference)
                    return whisperKit
                case .appleOnDevice:
                    guard availability.appleOnDeviceAvailable else {
                        throw TaktTranscriberError.onDeviceRecognitionUnsupported
                    }
                    if skippedLocal {
                        TaktListenStatusRelay.post("Using Apple on-device speech.")
                    }
                    cache.store(apple, preference: preference)
                    return apple
                }
            } catch {
                if candidate != .appleOnDevice { skippedLocal = true }
                lastError = error
            }
        }

        if let lastError {
            throw lastError
        }
        throw TaktTranscriberError.noOnDeviceEngineAvailable
    }
}

/// Local engines that may need a first-run weight download before listening.
protocol TaktSpeechModelPreparing: TaktSpeechTranscribing {
    func prepareModels() async throws
}

extension TaktFluidAudioTranscriber: TaktSpeechModelPreparing {}
extension TaktWhisperKitTranscriber: TaktSpeechModelPreparing {}

enum TaktSpeechEngines {
    static func makeDefault() -> any TaktSpeechTranscribing {
        TaktRoutedSpeechTranscriber()
    }
}

private final class EngineCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEngine: (any TaktSpeechTranscribing)?
    private var storedPreference: TaktSpeechEngineKind?

    var engine: (any TaktSpeechTranscribing)? {
        lock.lock()
        defer { lock.unlock() }
        return storedEngine
    }

    var preference: TaktSpeechEngineKind? {
        lock.lock()
        defer { lock.unlock() }
        return storedPreference
    }

    func store(_ engine: any TaktSpeechTranscribing, preference: TaktSpeechEngineKind) {
        lock.lock()
        storedEngine = engine
        storedPreference = preference
        lock.unlock()
    }
}
