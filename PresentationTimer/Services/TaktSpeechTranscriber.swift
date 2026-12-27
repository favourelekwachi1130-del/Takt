import AVFoundation
import Foundation
import Speech

/// Streaming speech-to-text. Implementations must be safe to start and stop from the
/// main actor and must not retain audio beyond the recognition request unless a
/// recording URL is provided for an on-device meeting file.
protocol TaktSpeechTranscribing: Sendable {
    /// Yields transcript chunks until cancelled or failed. A finished utterance restarts
    /// recognition; the stream itself ends only when the caller stops listening.
    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error>

    /// Asks a live stream to stop capture and flush the rest of the session.
    func requestStop()

    /// On-device transcription of a finished meeting file. Empty means this engine
    /// cannot re-read the recording; callers then keep the live session transcript.
    func transcribeRecording(at url: URL) async throws -> String

    /// Structured re-read of a finished meeting file. Default wraps the flat
    /// transcript as one unknown-language chunk. Engines that detect language
    /// should override this and keep the spoken words verbatim.
    func transcribeRecordingLines(at url: URL) async throws -> [TaktTranscriptChunk]

    /// Windowed re-read with progress in 0...1. Default ignores progress.
    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk]
}

extension TaktSpeechTranscribing {
    func transcriptStream(preferMagSafeListener: Bool) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        transcriptStream(preferMagSafeListener: preferMagSafeListener, recordingURL: nil)
    }

    func transcriptStream() -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        transcriptStream(preferMagSafeListener: false, recordingURL: nil)
    }

    func requestStop() {}

    func transcribeRecording(at url: URL) async throws -> String { "" }

    func transcribeRecordingLines(at url: URL) async throws -> [TaktTranscriptChunk] {
        let text = try await transcribeRecording(at: url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        return [TaktTranscriptChunk(text: text, isFinal: true, language: nil)]
    }

    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        progress?(0)
        let lines = try await transcribeRecordingLines(at: url)
        progress?(1)
        return lines
    }
}

enum TaktTranscriberError: Error, Equatable {
    case speechRecognitionDenied
    case microphoneDenied
    case recognizerUnavailable
    case onDeviceRecognitionUnsupported
    case localModelsUnavailable
    case noOnDeviceEngineAvailable
}

/// On-device `SFSpeechRecognizer` streaming. Privacy is the product: meeting and rehearsal
/// audio never leaves the phone (`requiresOnDeviceRecognition = true`; server fallback is
/// a deliberate opt-out, not a silent default).
final class TaktSpeechTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let locale: Locale
    private let allowServerFallback: Bool
    private let live = AppleLiveBox()

    init(locale: Locale = .current, allowServerFallback: Bool = false) {
        self.locale = locale
        self.allowServerFallback = allowServerFallback
    }

    func requestStop() {
        live.requestStop()
    }

    func transcribeRecording(at url: URL) async throws -> String {
        try await Self.requestSpeech()
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw TaktTranscriberError.recognizerUnavailable
        }
        if !recognizer.supportsOnDeviceRecognition, !allowServerFallback {
            throw TaktTranscriberError.onDeviceRecognitionUnsupported
        }
        let duration = TaktMeetingAudioLoader.duration(of: url)
        if duration <= TaktAudioChunkPlan.appleFileWindowSeconds {
            return try await Self.recognizeFile(url: url, recognizer: recognizer, onDevice: recognizer.supportsOnDeviceRecognition)
        }
        var parts: [String] = []
        var start: TimeInterval = 0
        while start < duration {
            let window = TaktMeetingAudioLoader.mono16kSamples(
                from: url,
                start: start,
                duration: TaktAudioChunkPlan.appleFileWindowSeconds
            )
            if window.isEmpty { break }
            let chunkURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("takt-apple-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: chunkURL) }
            try Self.writeMono16k(window, to: chunkURL)
            let text = try await Self.recognizeFile(
                url: chunkURL,
                recognizer: recognizer,
                onDevice: recognizer.supportsOnDeviceRecognition
            )
            if !text.isEmpty { parts.append(text) }
            start += TaktAudioChunkPlan.appleFileWindowSeconds
        }
        return parts.joined(separator: " ")
    }

    func transcribeRecordingLines(
        at url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        progress?(0)
        try await Self.requestSpeech()
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw TaktTranscriberError.recognizerUnavailable
        }
        if !recognizer.supportsOnDeviceRecognition, !allowServerFallback {
            throw TaktTranscriberError.onDeviceRecognitionUnsupported
        }
        let duration = TaktMeetingAudioLoader.duration(of: url)
        if duration <= TaktAudioChunkPlan.appleFileWindowSeconds {
            let text = try await Self.recognizeFile(
                url: url,
                recognizer: recognizer,
                onDevice: recognizer.supportsOnDeviceRecognition
            )
            progress?(1)
            guard !text.isEmpty else { return [] }
            return [
                TaktTranscriptChunk(
                    text: text,
                    isFinal: true,
                    language: TaktSpokenLanguage.tagged(engineLanguage: nil, text: text, previous: nil),
                    audioOffset: 0,
                    audioEnd: duration
                )
            ]
        }
        var chunks: [TaktTranscriptChunk] = []
        var start: TimeInterval = 0
        var lastLanguage: String?
        while start < duration {
            let window = TaktMeetingAudioLoader.mono16kSamples(
                from: url,
                start: start,
                duration: TaktAudioChunkPlan.appleFileWindowSeconds
            )
            if window.isEmpty { break }
            let chunkURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("takt-apple-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: chunkURL) }
            try Self.writeMono16k(window, to: chunkURL)
            let text = try await Self.recognizeFile(
                url: chunkURL,
                recognizer: recognizer,
                onDevice: recognizer.supportsOnDeviceRecognition
            )
            let end = min(duration, start + TaktAudioChunkPlan.appleFileWindowSeconds)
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
            progress?(min(1, end / max(duration, 0.1)))
            start += TaktAudioChunkPlan.appleFileWindowSeconds
        }
        progress?(1)
        return chunks
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            let state = StreamStateBox()
            state.task = Task { [self] in
                do {
                    try await Self.requestMicrophone()
                    try await Self.requestSpeech()
                    guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
                        throw TaktTranscriberError.recognizerUnavailable
                    }
                    if !recognizer.supportsOnDeviceRecognition, !allowServerFallback {
                        throw TaktTranscriberError.onDeviceRecognitionUnsupported
                    }

                    let audioEngine = AVAudioEngine()
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
                    try session.setActive(true, options: .notifyOthersOnDeactivation)
                    if preferMagSafeListener {
                        try TaktMagSafeListener.preferListenerInput(session: session)
                    }

                    let inputNode = audioEngine.inputNode
                    let format = inputNode.outputFormat(forBus: 0)
                    let box = RecognitionBox()
                    live.attach(box)
                    if let recordingURL {
                        box.writer = try TaktMeetingAudioWriter(url: recordingURL, format: format)
                    }

                    state.cleanup = {
                        live.requestStop()
                        box.stopped = true
                        box.request?.endAudio()
                        audioEngine.stop()
                        inputNode.removeTap(onBus: 0)
                        box.writer?.close()
                        try? session.setActive(false, options: .notifyOthersOnDeactivation)
                    }

                    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                        box.request?.append(buffer)
                        box.writer?.append(buffer)
                        if recordingURL != nil, let copy = TaktPCMBufferCopy.copy(buffer) {
                            TaktMeetingSampleStore.shared.append(copy)
                        }
                    }
                    audioEngine.prepare()
                    try audioEngine.start()

                    // Apple can end a request after about a minute, and a timeout
                    // often arrives without isFinal. Commit the last partial before
                    // restarting so an 80-second meeting does not keep only the tail.
                    var sessionElapsed: TimeInterval = 0
                    while !box.stopped {
                        let request = SFSpeechAudioBufferRecognitionRequest()
                        request.shouldReportPartialResults = true
                        if recognizer.supportsOnDeviceRecognition {
                            request.requiresOnDeviceRecognition = true
                        }
                        let hints = TaktListenHints.terms
                        if !hints.isEmpty {
                            request.contextualStrings = hints
                        }
                        box.request = request
                        box.lastPartial = ""
                        box.didFinalize = false
                        let started = Date()

                        let segmentWatch = Task {
                            while !Task.isCancelled, !box.stopped {
                                try? await Task.sleep(for: .seconds(1))
                                if Date().timeIntervalSince(started) >= 45 {
                                    request.endAudio()
                                    break
                                }
                            }
                        }

                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            let gate = ResumeGate()
                            box.task = recognizer.recognitionTask(with: request) { result, error in
                                if let result {
                                    let text = result.bestTranscription.formattedString
                                    box.lastPartial = text
                                    if result.isFinal {
                                        box.didFinalize = true
                                    }
                                    let bounds = Self.segmentBounds(
                                        result.bestTranscription.segments,
                                        sessionElapsed: sessionElapsed
                                    )
                                    continuation.yield(
                                        TaktTranscriptChunk(
                                            text: text,
                                            isFinal: result.isFinal,
                                            language: TaktSpokenLanguage.tagged(
                                                engineLanguage: nil,
                                                text: text,
                                                previous: nil
                                            ),
                                            audioOffset: bounds?.start,
                                            audioEnd: bounds?.end,
                                            confidence: bounds?.confidence
                                        )
                                    )
                                }
                                if error != nil || (result?.isFinal ?? false) {
                                    gate.resume(done)
                                }
                            }
                        }
                        segmentWatch.cancel()
                        request.endAudio()
                        if !box.didFinalize {
                            let leftover = box.lastPartial.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !leftover.isEmpty {
                                continuation.yield(
                                    TaktTranscriptChunk(
                                        text: leftover,
                                        isFinal: true,
                                        language: TaktSpokenLanguage.tagged(
                                            engineLanguage: nil,
                                            text: leftover,
                                            previous: nil
                                        ),
                                        audioOffset: sessionElapsed,
                                        audioEnd: sessionElapsed + Date().timeIntervalSince(started)
                                    )
                                )
                            }
                        }
                        sessionElapsed += Date().timeIntervalSince(started)
                        box.task = nil
                        if box.stopped { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [live] _ in
                live.requestStop()
                state.cleanup?()
            }
        }
    }

    /// Word timestamps from Apple's on-device recognizer bound the line.
    private static func segmentBounds(
        _ segments: [SFSpeechTranscriptionSegment],
        sessionElapsed: TimeInterval
    ) -> (start: TimeInterval, end: TimeInterval, confidence: Double?)? {
        guard let first = segments.first, let last = segments.last else { return nil }
        let start = sessionElapsed + first.timestamp
        let end = sessionElapsed + last.timestamp + last.duration
        let values = segments.map { Double($0.confidence) }.filter { $0 > 0 }
        let confidence = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        return (start, max(end, start), confidence)
    }

    private static func requestMicrophone() async throws {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { throw TaktTranscriberError.microphoneDenied }
    }

    private static func requestSpeech() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw TaktTranscriberError.speechRecognitionDenied
        }
    }

    private static func recognizeFile(
        url: URL,
        recognizer: SFSpeechRecognizer,
        onDevice: Bool
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = false
            if onDevice {
                request.requiresOnDeviceRecognition = true
            }
            let hints = TaktListenHints.terms
            if !hints.isEmpty {
                request.contextualStrings = hints
            }
            let gate = ResumeGate()
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    gate.resumeThrowing(continuation, error)
                    return
                }
                guard let result, result.isFinal else { return }
                gate.resumeReturning(
                    continuation,
                    result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }
    }

    private static func writeMono16k(_ samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: TaktAudioResampler.whisperSampleRate,
            channels: 1,
            interleaved: false
        ),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channel = buffer.floatChannelData?[0] else {
            throw TaktTranscriberError.recognizerUnavailable
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}

private final class StreamStateBox: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}

private final class RecognitionBox: @unchecked Sendable {
    var request: SFSpeechAudioBufferRecognitionRequest?
    var task: SFSpeechRecognitionTask?
    var writer: TaktMeetingAudioWriter?
    var stopped = false
    var lastPartial = ""
    var didFinalize = false
}

private final class AppleLiveBox: @unchecked Sendable {
    private let lock = NSLock()
    private var box: RecognitionBox?

    func attach(_ box: RecognitionBox) {
        lock.lock()
        self.box = box
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        let box = self.box
        lock.unlock()
        box?.stopped = true
        box?.request?.endAudio()
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func resume(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        continuation.resume()
    }

    func resumeReturning(_ continuation: CheckedContinuation<String, Error>, _ value: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        continuation.resume(returning: value)
    }

    func resumeThrowing(_ continuation: CheckedContinuation<String, Error>, _ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        continuation.resume(throwing: error)
    }
}
