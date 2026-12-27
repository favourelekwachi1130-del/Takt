import AVFoundation
import Foundation

#if canImport(FluidAudio)
import FluidAudio
#endif

/// On-device FluidAudio Parakeet Ultra streaming. Meeting audio is fed from
/// Takt's own tap so MagSafe routing and the CAF writer stay under Takt's
/// control. Meeting speaker turns are clustered separately and stay anonymous.
final class TaktFluidAudioTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let live = FluidLiveBox()

    func requestStop() {
        live.requestStop()
    }

    func transcribeRecording(at url: URL) async throws -> String {
        try await transcribeRecording(at: url, progress: nil)
    }

    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        #if canImport(FluidAudio)
        let total = TaktMeetingAudioLoader.duration(of: url)
        guard total > 0 else { return [] }
        let windowSeconds = TaktAudioChunkPlan.fileWindowSeconds
        var chunks: [TaktTranscriptChunk] = []
        var start: TimeInterval = 0
        var lastLanguage: String?
        progress?(0)
        while start < total {
            let window = TaktMeetingAudioLoader.mono16kSamples(
                from: url,
                start: start,
                duration: windowSeconds
            )
            if window.isEmpty { break }
            let text = try await transcribeSamples(window)
            let end = min(total, start + Double(window.count) / TaktAudioResampler.whisperSampleRate)
            if !text.isEmpty {
                let language = TaktSpokenLanguage.tagged(
                    engineLanguage: nil,
                    text: text,
                    previous: lastLanguage
                )
                lastLanguage = language ?? lastLanguage
                chunks.append(
                    TaktTranscriptChunk(
                        text: text,
                        isFinal: true,
                        language: language,
                        audioOffset: start,
                        audioEnd: end
                    )
                )
            }
            progress?(min(1, end / total))
            if end >= total { break }
            start += max(0.1, windowSeconds - TaktAudioChunkPlan.liveOverlapSeconds)
        }
        progress?(1)
        return chunks
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

    private func transcribeSamples(_ samples: [Float]) async throws -> String {
        #if canImport(FluidAudio)
        let models = try await AsrModels.downloadAndLoad(version: .ultra)
        let manager = SlidingWindowAsrManager(config: .streaming)
        try await manager.loadModels(models)
        try await manager.startStreaming(source: .system)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: TaktAudioResampler.whisperSampleRate,
            channels: 1,
            interleaved: false
        ),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channel = buffer.floatChannelData?[0] else {
            throw TaktTranscriberError.localModelsUnavailable
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }
        await manager.streamAudio(buffer)
        let text = try await manager.finish()
        await manager.cleanup()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

    private func transcribeRecording(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> String {
        #if canImport(FluidAudio)
        let models = try await AsrModels.downloadAndLoad(version: .ultra)
        let manager = SlidingWindowAsrManager(config: .streaming)
        try await manager.loadModels(models)
        try await manager.startStreaming(source: .system)
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 4_096
        let total = max(file.length, 1)
        progress?(0)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
            try file.read(into: buffer, frameCount: min(chunk, AVAudioFrameCount(file.length - file.framePosition)))
            if buffer.frameLength == 0 { break }
            await manager.streamAudio(buffer)
            progress?(min(1, Double(file.framePosition) / Double(total)))
        }
        let text = try await manager.finish()
        await manager.cleanup()
        progress?(1)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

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
                        state: state,
                        live: live
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.userSafeError(error))
                }
            }
            continuation.onTermination = { [live] _ in
                live.requestStop()
                state.cleanup?()
            }
        }
    }

    private static func run(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation,
        state: StreamStateBox,
        live: FluidLiveBox
    ) async throws {
        #if canImport(FluidAudio)
        try await TaktSpeechPermissions.requestMicrophone()
        let capture = TaktLiveAudioCapture()
        live.attach(capture)
        state.cleanup = {
            capture.stop()
        }

        let audioBox = FluidAudioBufferStream()
        // Record first so a slow or failed model download still keeps the meeting.
        try capture.start(
            preferMagSafeListener: preferMagSafeListener,
            recordingURL: recordingURL
        ) { buffer in
            audioBox.yield(buffer)
        }

        let models = try await AsrModels.downloadAndLoad(version: .ultra)
        let manager = SlidingWindowAsrManager(config: .streaming)
        try await manager.loadModels(models)
        try await manager.startStreaming(source: .system)

        // Subscribe before audio so the opening windows are not missed.
        var lastConfirmed = ""
        var lastLanguage: String?
        let clock = FluidSampleClock()
        var session = TaktSessionTranscript()
        let updates = await manager.transcriptionUpdates
        let consume = Task {
            for await update in updates {
                if Task.isCancelled { break }
                if let delta = TaktConfirmedTranscriptDelta.consume(
                    confirmed: update.confirmedTranscript,
                    lastConfirmed: &lastConfirmed
                ) {
                    session.appendFinal(delta)
                    let language = TaktSpokenLanguage.tagged(
                        engineLanguage: nil,
                        text: delta,
                        previous: lastLanguage
                    )
                    lastLanguage = language ?? lastLanguage
                    let end = clock.seconds
                    continuation.yield(
                        TaktTranscriptChunk(
                            text: delta,
                            isFinal: true,
                            language: language,
                            audioOffset: max(0, end - 1.6),
                            audioEnd: end
                        )
                    )
                }

                let volatile = update.volatileTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !volatile.isEmpty {
                    session.setPartial(volatile)
                    let language = TaktSpokenLanguage.tagged(
                        engineLanguage: nil,
                        text: volatile,
                        previous: lastLanguage
                    )
                    continuation.yield(TaktTranscriptChunk(text: volatile, isFinal: false, language: language))
                }
            }
        }

        let feeder = Task {
            for await buffer in audioBox.stream {
                if Task.isCancelled { break }
                clock.add(TaktAudioResampler.mono16kSamples(from: buffer).count)
                await manager.streamAudio(buffer)
            }
        }

        while !capture.isStopped {
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled {
                capture.stop()
            }
        }
        audioBox.finish()
        await feeder.value

        capture.stop()
        let remainder = (try? await manager.finish())?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        consume.cancel()
        if let delta = TaktConfirmedTranscriptDelta.remainder(
            full: remainder,
            lastConfirmed: lastConfirmed,
            liveText: session.liveText
        ) {
            continuation.yield(
                TaktTranscriptChunk(
                    text: delta,
                    isFinal: true,
                    language: TaktSpokenLanguage.tagged(
                        engineLanguage: nil,
                        text: delta,
                        previous: lastLanguage
                    ),
                    audioOffset: max(0, clock.seconds - 1.6),
                    audioEnd: clock.seconds
                )
            )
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

/// Serial hop from the mic tap into FluidAudio. One stream, not one Task per buffer.
private final class FluidAudioBufferStream: @unchecked Sendable {
    let stream: AsyncStream<AVAudioPCMBuffer>
    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation

    init() {
        var captured: AsyncStream<AVAudioPCMBuffer>.Continuation?
        stream = AsyncStream { continuation in
            captured = continuation
        }
        continuation = captured!
    }

    func yield(_ buffer: AVAudioPCMBuffer) {
        continuation.yield(buffer)
    }

    func finish() {
        continuation.finish()
    }
}

private final class StreamStateBox: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}

private final class FluidSampleClock: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = 0

    var seconds: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples) / TaktAudioResampler.whisperSampleRate
    }

    func add(_ count: Int) {
        lock.lock()
        samples += count
        lock.unlock()
    }
}

private final class FluidLiveBox: @unchecked Sendable {
    private let lock = NSLock()
    private var capture: TaktLiveAudioCapture?

    func attach(_ capture: TaktLiveAudioCapture) {
        lock.lock()
        self.capture = capture
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        let capture = self.capture
        lock.unlock()
        capture?.stop()
    }
}
