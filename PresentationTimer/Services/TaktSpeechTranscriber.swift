import AVFoundation
import Foundation
import Speech

/// The coach's ears: streaming speech-to-text. Implementations must be safe to start
/// and stop from the main actor and must not retain audio beyond the recognition request.
protocol TaktSpeechTranscribing: Sendable {
    /// Yields transcript chunks (partials and finals) until cancelled or failed.
    func transcriptStream() -> AsyncThrowingStream<TaktTranscriptChunk, Error>
}

enum TaktTranscriberError: Error, Equatable {
    case speechRecognitionDenied
    case recognizerUnavailable
    case onDeviceRecognitionUnsupported
}

/// On-device `SFSpeechRecognizer` streaming. Privacy is the product: rehearsal audio of
/// an unreleased pitch never leaves the phone (`requiresOnDeviceRecognition = true`;
/// server fallback is a deliberate opt-out, not a silent default).
final class TaktSpeechTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let locale: Locale
    /// Product decision: when the device lacks on-device recognition for the locale,
    /// fail loudly rather than silently uploading rehearsal audio.
    private let allowServerFallback: Bool

    init(locale: Locale = Locale(identifier: "en_US"), allowServerFallback: Bool = false) {
        self.locale = locale
        self.allowServerFallback = allowServerFallback
    }

    func transcriptStream() -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            // onTermination may only be set once — route all cleanup through one box.
            let state = StreamStateBox()
            state.task = Task {
                do {
                    try await Self.requestAuthorization()
                    guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
                        throw TaktTranscriberError.recognizerUnavailable
                    }
                    if !recognizer.supportsOnDeviceRecognition, !allowServerFallback {
                        throw TaktTranscriberError.onDeviceRecognitionUnsupported
                    }

                    let audioEngine = AVAudioEngine()
                    let request = SFSpeechAudioBufferRecognitionRequest()
                    request.shouldReportPartialResults = true
                    if recognizer.supportsOnDeviceRecognition {
                        request.requiresOnDeviceRecognition = true
                    }

                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
                    try session.setActive(true, options: .notifyOthersOnDeactivation)

                    let inputNode = audioEngine.inputNode
                    let format = inputNode.outputFormat(forBus: 0)
                    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                        request.append(buffer)
                    }

                    audioEngine.prepare()
                    try audioEngine.start()

                    let recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                        if let result {
                            continuation.yield(
                                TaktTranscriptChunk(
                                    text: result.bestTranscription.formattedString,
                                    isFinal: result.isFinal
                                )
                            )
                        }
                        if error != nil || (result?.isFinal ?? false) {
                            continuation.finish()
                        }
                    }

                    state.cleanup = {
                        recognitionTask.cancel()
                        audioEngine.stop()
                        inputNode.removeTap(onBus: 0)
                        request.endAudio()
                        try? session.setActive(false, options: .notifyOthersOnDeactivation)
                    }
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

    private static func requestAuthorization() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw TaktTranscriberError.speechRecognitionDenied
        }
    }
}

/// Mutable stream state shared between the producer task and the single onTermination handler.
private final class StreamStateBox: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}
