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
                    try await self.runStream(
                        preferMagSafeListener: preferMagSafeListener,
                        recordingURL: recordingURL,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                self.requestStop()
                task.cancel()
            }
        }
    }

    func requestStop() {
        cache.engine?.requestStop()
    }

    func transcribeRecording(at url: URL) async throws -> String {
        let lines = try await transcribeRecordingLines(at: url)
        return lines.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribeRecordingLines(at url: URL) async throws -> [TaktTranscriptChunk] {
        try await transcribeRecordingLines(at: url, progress: nil)
    }

    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        let engines = try enginesForFileReread()
        var lastError: Error?
        for (index, engine) in engines.enumerated() {
            do {
                try await prepareIfNeeded(engine.preparing)
                cache.store(engine.transcriber, preference: preferenceProvider())
                let lines = try await engine.transcriber.transcribeRecordingLines(at: url, progress: progress)
                if !lines.isEmpty || index == engines.count - 1 {
                    return lines
                }
            } catch {
                lastError = error
            }
        }
        if let lastError {
            throw lastError
        }
        return []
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
                let engine = try engine(for: candidate, availability: availability, skippedLocal: skippedLocal)
                try await prepareIfNeeded(engine.preparing)
                cache.store(engine.transcriber, preference: preference)
                return engine.transcriber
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

    private func runStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation
    ) async throws {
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
            if Task.isCancelled { throw CancellationError() }
            var heardSpeech = false
            do {
                let engine = try engine(for: candidate, availability: availability, skippedLocal: skippedLocal)
                cache.store(engine.transcriber, preference: preference)
                for try await chunk in engine.transcriber.transcriptStream(
                    preferMagSafeListener: preferMagSafeListener,
                    recordingURL: recordingURL
                ) {
                    heardSpeech = true
                    continuation.yield(chunk)
                }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if heardSpeech { throw error }
                if candidate != .appleOnDevice {
                    skippedLocal = true
                    TaktListenStatusRelay.post("Trying another listening path on this iPhone.")
                }
            }
        }

        if let lastError {
            throw lastError
        }
        throw TaktTranscriberError.noOnDeviceEngineAvailable
    }

    private func enginesForFileReread() throws -> [(transcriber: any TaktSpeechTranscribing, preparing: (any TaktSpeechModelPreparing)?)] {
        TaktSpeechEngineSelector.linkedCandidates(
            preference: preferenceProvider(),
            availability: availabilityProvider()
        ).compactMap { candidate in
            try? engine(for: candidate, availability: availabilityProvider(), skippedLocal: false)
        }.map { ($0.transcriber, $0.preparing) }
    }

    private func engine(
        for candidate: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        skippedLocal: Bool
    ) throws -> (transcriber: any TaktSpeechTranscribing, preparing: (any TaktSpeechModelPreparing)?) {
        switch candidate {
        case .automatic:
            throw TaktTranscriberError.noOnDeviceEngineAvailable
        case .fluidAudio:
            return (fluidAudio, fluidAudio)
        case .whisperKit:
            return (whisperKit, whisperKit)
        case .appleOnDevice:
            guard availability.appleOnDeviceAvailable else {
                throw TaktTranscriberError.onDeviceRecognitionUnsupported
            }
            if skippedLocal {
                TaktListenStatusRelay.post("Using Apple on-device speech.")
            }
            return (apple, nil)
        }
    }

    private func prepareIfNeeded(_ preparing: (any TaktSpeechModelPreparing)?) async throws {
        try await preparing?.prepareModels()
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
