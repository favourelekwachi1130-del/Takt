import AVFoundation
import Foundation

#if canImport(WhisperKit)
import WhisperKit
#endif

/// On-device WhisperKit transcription. Capture stays on Takt's tap so meeting
/// audio can be written locally and MagSafe input can be preferred. Meeting
/// speaker clustering, when available, stays anonymous.
final class TaktWhisperKitTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    /// `small` is the accuracy/size tradeoff that still fits an iPhone.
    static let modelName = "small"

    func prepareModels() async throws {
        #if canImport(WhisperKit)
        do {
            _ = try await Self.loadKit()
        } catch {
            throw TaktTranscriberError.localModelsUnavailable
        }
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            let state = StreamStateBox()
            state.task = Task {
                do {
                    try await Self.run(
                        preferMagSafeListener: preferMagSafeListener,
                        recordingURL: recordingURL,
                        continuation: continuation,
                        state: state
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.userSafeError(error))
                }
            }
            continuation.onTermination = { _ in
                state.task?.cancel()
                state.cleanup?()
            }
        }
    }

    #if canImport(WhisperKit)
    private static func loadKit() async throws -> WhisperKit {
        let config = WhisperKitConfig(
            model: modelName,
            verbose: false,
            logLevel: .error,
            load: true,
            download: true
        )
        return try await WhisperKit(config)
    }
    #endif

    private static func run(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation,
        state: StreamStateBox
    ) async throws {
        #if canImport(WhisperKit)
        try await TaktSpeechPermissions.requestMicrophone()
        let kit = try await loadKit()
        let capture = TaktLiveAudioCapture()
        let samples = SampleBox()
        state.cleanup = {
            capture.stop()
            samples.stopped = true
        }

        try capture.start(
            preferMagSafeListener: preferMagSafeListener,
            recordingURL: recordingURL
        ) { buffer in
            samples.append(TaktAudioResampler.mono16kSamples(from: buffer))
        }

        var committed = ""
        var lastPartial = ""
        var silentTicks = 0
        let tickSamples = Int(TaktAudioResampler.whisperSampleRate * 1.6)
        let maxWindow = Int(TaktAudioResampler.whisperSampleRate * 12)

        while !Task.isCancelled, !capture.isStopped, !samples.stopped {
            try await Task.sleep(for: .milliseconds(400))
            let snapshot = samples.snapshot()
            guard snapshot.count >= tickSamples else { continue }

            let window = snapshot.count > maxWindow ? Array(snapshot.suffix(maxWindow)) : snapshot
            let energy = TaktAudioResampler.rms(Array(window.suffix(tickSamples)))
            if energy < 0.012 {
                silentTicks += 1
            } else {
                silentTicks = 0
            }

            let text = try await transcribe(kit: kit, samples: window)
            if !text.isEmpty, text != lastPartial {
                lastPartial = text
                continuation.yield(TaktTranscriptChunk(text: text, isFinal: false))
            }

            let shouldCommit = snapshot.count >= maxWindow || (silentTicks >= 3 && !text.isEmpty)
            if shouldCommit, !text.isEmpty {
                continuation.yield(TaktTranscriptChunk(text: text, isFinal: true))
                committed = text
                lastPartial = ""
                silentTicks = 0
                samples.dropPrefix(max(0, snapshot.count - Int(TaktAudioResampler.whisperSampleRate * 0.4)))
            }
        }

        capture.stop()
        let leftover = samples.snapshot()
        if leftover.count > Int(TaktAudioResampler.whisperSampleRate * 0.4) {
            let text = try await transcribe(kit: kit, samples: leftover)
            if !text.isEmpty, text != committed {
                continuation.yield(TaktTranscriptChunk(text: text, isFinal: true))
            }
        } else if !lastPartial.isEmpty {
            continuation.yield(TaktTranscriptChunk(text: lastPartial, isFinal: true))
        }
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

    /// Hides SDK brand names from errors shown to the user. Known Takt errors pass through.
    private static func userSafeError(_ error: Error) -> Error {
        if error is TaktTranscriberError || error is TaktListenError || error is CancellationError {
            return error
        }
        if TaktUserFacingSpeechCopy.containsBrandName(error.localizedDescription) {
            return TaktTranscriberError.localModelsUnavailable
        }
        return error
    }

    #if canImport(WhisperKit)
    private static func transcribe(kit: WhisperKit, samples: [Float]) async throws -> String {
        let results = try await kit.transcribe(audioArray: samples)
        let text = results
            .map(\.text)
            .joined(separator: " ")
            .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }
    #endif
}

private final class StreamStateBox: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}

private final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    var stopped = false

    func append(_ chunk: [Float]) {
        lock.lock()
        samples.append(contentsOf: chunk)
        lock.unlock()
    }

    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    func dropPrefix(_ count: Int) {
        lock.lock()
        if count > 0, count < samples.count {
            samples.removeFirst(count)
        } else if count >= samples.count {
            samples.removeAll(keepingCapacity: true)
        }
        lock.unlock()
    }
}
