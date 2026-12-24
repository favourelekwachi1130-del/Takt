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
}

extension TaktSpeechTranscribing {
    func transcriptStream(preferMagSafeListener: Bool) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        transcriptStream(preferMagSafeListener: preferMagSafeListener, recordingURL: nil)
    }

    func transcriptStream() -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        transcriptStream(preferMagSafeListener: false, recordingURL: nil)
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

    init(locale: Locale = .current, allowServerFallback: Bool = false) {
        self.locale = locale
        self.allowServerFallback = allowServerFallback
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            let state = StreamStateBox()
            state.task = Task {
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
                    if let recordingURL {
                        box.writer = try TaktMeetingAudioWriter(url: recordingURL, format: format)
                    }

                    state.cleanup = {
                        box.stopped = true
                        box.task?.cancel()
                        audioEngine.stop()
                        inputNode.removeTap(onBus: 0)
                        box.request?.endAudio()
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

                    // Apple ends a recognition task when an utterance is final. A meeting
                    // lasts longer than one utterance, so restart until the caller stops.
                    while !Task.isCancelled, !box.stopped {
                        let request = SFSpeechAudioBufferRecognitionRequest()
                        request.shouldReportPartialResults = true
                        if recognizer.supportsOnDeviceRecognition {
                            request.requiresOnDeviceRecognition = true
                        }
                        box.request = request

                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            let gate = ResumeGate()
                            box.task = recognizer.recognitionTask(with: request) { result, error in
                                if let result {
                                    continuation.yield(
                                        TaktTranscriptChunk(
                                            text: result.bestTranscription.formattedString,
                                            isFinal: result.isFinal
                                        )
                                    )
                                }
                                if error != nil || (result?.isFinal ?? false) {
                                    gate.resume(done)
                                }
                            }
                        }
                        request.endAudio()
                        box.task = nil
                        if box.stopped || Task.isCancelled { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                state.task?.cancel()
                state.cleanup?()
            }
        }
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
}
