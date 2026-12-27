import Foundation

/// Picks a local listening engine, downloads weights if needed, and falls back
/// without ever sending meeting audio off the device.
final class TaktRoutedSpeechTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let preferenceProvider: @Sendable () -> TaktSpeechEngineKind
    private let availabilityProvider: @Sendable () -> TaktSpeechEngineAvailability
    private let measurementsProvider: @Sendable () -> [TaktSpeechEngineMeasurement]
    private let fluidAudio: any TaktSpeechModelPreparing
    private let whisperKit: any TaktSpeechModelPreparing
    private let speechAnalyzer: any TaktSpeechModelPreparing
    private let apple: any TaktSpeechTranscribing
    private let cache = EngineCache()

    init(
        preferenceProvider: @escaping @Sendable () -> TaktSpeechEngineKind = { TaktSpeechEnginePreference.current },
        availabilityProvider: @escaping @Sendable () -> TaktSpeechEngineAvailability = { .current() },
        measurementsProvider: @escaping @Sendable () -> [TaktSpeechEngineMeasurement] = { TaktSpeechEngineMeasurements.recorded },
        fluidAudio: any TaktSpeechModelPreparing = TaktFluidAudioTranscriber(),
        whisperKit: any TaktSpeechModelPreparing = TaktWhisperKitTranscriber(),
        speechAnalyzer: any TaktSpeechModelPreparing = TaktSpeechAnalyzerTranscriber(),
        apple: any TaktSpeechTranscribing = TaktSpeechTranscriber()
    ) {
        self.preferenceProvider = preferenceProvider
        self.availabilityProvider = availabilityProvider
        self.measurementsProvider = measurementsProvider
        self.fluidAudio = fluidAudio
        self.whisperKit = whisperKit
        self.speechAnalyzer = speechAnalyzer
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
        let engines = try await enginesForFileReread()
        let roles = TaktSpeechEngineQualityBar.roles(
            availability: availabilityProvider(),
            measurements: measurementsProvider()
        )
        var lastError: Error?
        var byKind: [TaktSpeechEngineKind: [TaktTranscriptChunk]] = [:]
        for engine in engines {
            do {
                try await prepareIfNeeded(engine.preparing)
                let lines = try await engine.transcriber.transcribeRecordingLines(at: url, progress: progress)
                if !lines.isEmpty {
                    byKind[engine.kind] = lines
                }
            } catch {
                lastError = error
            }
        }
        let combined = TaktTranscriptAssembly.combine(
            words: byKind[roles.words] ?? [],
            timing: byKind[roles.timing] ?? [],
            speakerTiming: byKind[roles.speakerTiming] ?? []
        )
        if !combined.isEmpty {
            if let wordEngine = engines.first(where: { $0.kind == roles.words }) {
                cache.store(wordEngine.transcriber, kind: roles.words, preference: preferenceProvider())
            }
            return combined
        }
        if let first = byKind.first {
            return first.value
        }
        if let lastError, engines.isEmpty == false {
            // Empty reread keeps the live transcript. A hard failure on the
            // listening engine is reported only when every same-or-stronger path failed
            // and none returned lines.
            if cache.kind != nil {
                return []
            }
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
        await TaktSpeechAnalyzerSupport.refresh()
        let preference = preferenceProvider()
        let availability = availabilityProvider()
        let candidates = TaktSpeechEngineSelector.linkedCandidates(
            preference: preference,
            availability: availability,
            measurements: measurementsProvider()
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
                cache.store(engine.transcriber, kind: candidate, preference: preference)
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
        await TaktSpeechAnalyzerSupport.refresh()
        let preference = preferenceProvider()
        let availability = availabilityProvider()
        let candidates = TaktSpeechEngineSelector.linkedCandidates(
            preference: preference,
            availability: availability,
            measurements: measurementsProvider()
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
                cache.store(engine.transcriber, kind: candidate, preference: preference)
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

    private func enginesForFileReread() async throws -> [(kind: TaktSpeechEngineKind, transcriber: any TaktSpeechTranscribing, preparing: (any TaktSpeechModelPreparing)?)] {
        await TaktSpeechAnalyzerSupport.refresh()
        let availability = availabilityProvider()
        return TaktSpeechEngineSelector.rereadOrder(
            listened: cache.kind,
            preference: preferenceProvider(),
            availability: availability,
            measurements: measurementsProvider()
        ).compactMap { candidate in
            try? engine(for: candidate, availability: availability, skippedLocal: false)
        }.map { ($0.kind, $0.transcriber, $0.preparing) }
    }

    private func engine(
        for candidate: TaktSpeechEngineKind,
        availability: TaktSpeechEngineAvailability,
        skippedLocal: Bool
    ) throws -> (kind: TaktSpeechEngineKind, transcriber: any TaktSpeechTranscribing, preparing: (any TaktSpeechModelPreparing)?) {
        switch candidate {
        case .automatic:
            throw TaktTranscriberError.noOnDeviceEngineAvailable
        case .fluidAudio:
            return (candidate, fluidAudio, fluidAudio)
        case .whisperKit:
            return (candidate, whisperKit, whisperKit)
        case .speechAnalyzer:
            guard availability.speechAnalyzerAvailable else {
                throw TaktTranscriberError.localModelsUnavailable
            }
            return (candidate, speechAnalyzer, speechAnalyzer)
        case .appleOnDevice:
            guard availability.appleOnDeviceAvailable else {
                throw TaktTranscriberError.onDeviceRecognitionUnsupported
            }
            if skippedLocal {
                TaktListenStatusRelay.post("Using Apple on-device speech.")
            }
            return (candidate, apple, nil)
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
        TaktSpeechEngineMeasurements.loadFromDiskIfPresent()
        return TaktRoutedSpeechTranscriber()
    }
}

private final class EngineCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEngine: (any TaktSpeechTranscribing)?
    private var storedPreference: TaktSpeechEngineKind?
    private var storedKind: TaktSpeechEngineKind?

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

    var kind: TaktSpeechEngineKind? {
        lock.lock()
        defer { lock.unlock() }
        return storedKind
    }

    func store(_ engine: any TaktSpeechTranscribing, kind: TaktSpeechEngineKind, preference: TaktSpeechEngineKind) {
        lock.lock()
        storedEngine = engine
        storedKind = kind
        storedPreference = preference
        lock.unlock()
    }
}
