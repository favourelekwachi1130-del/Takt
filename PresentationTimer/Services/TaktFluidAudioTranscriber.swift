import AVFoundation
import Foundation

#if canImport(FluidAudio)
import FluidAudio
#endif

/// On-device FluidAudio Parakeet Ultra streaming. Meeting audio is fed from
/// Takt's own tap so MagSafe routing and the CAF writer stay under Takt's
/// control. Meeting speaker turns are clustered separately and stay anonymous.
final class TaktFluidAudioTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    func prepareModels() async throws {
        #if canImport(FluidAudio)
        do {
            let models = try await AsrModels.downloadAndLoad(version: .ultra)
            let manager = SlidingWindowAsrManager(config: .streaming)
            try await manager.loadModels(models)
            await manager.cleanup()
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

    private static func run(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation,
        state: StreamStateBox
    ) async throws {
        #if canImport(FluidAudio)
        try await TaktSpeechPermissions.requestMicrophone()
        let models = try await AsrModels.downloadAndLoad(version: .ultra)
        let manager = SlidingWindowAsrManager(config: .streaming)
        try await manager.loadModels(models)
        try await manager.startStreaming(source: .system)

        let capture = TaktLiveAudioCapture()
        state.cleanup = {
            capture.stop()
            Task { await manager.cancel() }
        }

        try capture.start(
            preferMagSafeListener: preferMagSafeListener,
            recordingURL: recordingURL
        ) { buffer in
            Task { await manager.streamAudio(buffer) }
        }

        var lastConfirmed = ""
        let updates = await manager.transcriptionUpdates
        let consume = Task {
            for await update in updates {
                if Task.isCancelled { break }
                let confirmed = update.confirmedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                if confirmed.count > lastConfirmed.count, confirmed.hasPrefix(lastConfirmed) {
                    let delta = String(confirmed.dropFirst(lastConfirmed.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !delta.isEmpty {
                        continuation.yield(TaktTranscriptChunk(text: delta, isFinal: true))
                    }
                    lastConfirmed = confirmed
                } else if !confirmed.isEmpty, confirmed != lastConfirmed {
                    continuation.yield(TaktTranscriptChunk(text: confirmed, isFinal: true))
                    lastConfirmed = confirmed
                }

                let volatile = update.volatileTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !update.isConfirmed, !volatile.isEmpty {
                    continuation.yield(TaktTranscriptChunk(text: volatile, isFinal: false))
                }
            }
        }

        while !Task.isCancelled, !capture.isStopped {
            try await Task.sleep(for: .milliseconds(120))
        }

        capture.stop()
        let remainder = (try? await manager.finish())?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        consume.cancel()
        if remainder.count > lastConfirmed.count, remainder.hasPrefix(lastConfirmed) {
            let delta = String(remainder.dropFirst(lastConfirmed.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !delta.isEmpty {
                continuation.yield(TaktTranscriptChunk(text: delta, isFinal: true))
            }
        } else if !remainder.isEmpty, lastConfirmed.isEmpty {
            continuation.yield(TaktTranscriptChunk(text: remainder, isFinal: true))
        }
        await manager.cleanup()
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
}

private final class StreamStateBox: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}
