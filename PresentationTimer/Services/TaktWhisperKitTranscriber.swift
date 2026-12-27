import AVFoundation
import Foundation

#if canImport(WhisperKit)
import WhisperKit
#endif

/// On-device WhisperKit transcription. Capture stays on Takt's tap so meeting
/// audio can be written locally and MagSafe input can be preferred. Meeting
/// speaker clustering, when available, stays anonymous.
final class TaktWhisperKitTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    /// Stronger local multilingual weights. Older devices fall through
    /// the existing local engine order when this model cannot load.
    static let modelName = "large-v3-v20240930_turbo_632MB"
    private let live = WhisperLiveBox()

    func requestStop() {
        live.requestStop()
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
        #if canImport(WhisperKit)
        let kit = try await Self.loadKit()
        return try await Self.transcribeRecordingFile(kit: kit, url: url, progress: progress)
        #else
        throw TaktTranscriberError.localModelsUnavailable
        #endif
    }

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

    #if canImport(WhisperKit)
    private static func loadKit() async throws -> WhisperKit {
        TaktListenStatusRelay.post("Preparing listening…")
        let config = WhisperKitConfig(
            model: modelName,
            verbose: false,
            logLevel: .error,
            load: true,
            download: true
        )
        let kit = try await WhisperKit(config)
        TaktListenStatusRelay.post("Listening.")
        return kit
    }
    #endif

    private static func run(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation,
        state: StreamStateBox,
        live: WhisperLiveBox
    ) async throws {
        #if canImport(WhisperKit)
        try await TaktSpeechPermissions.requestMicrophone()
        let capture = TaktLiveAudioCapture()
        let samples = SampleBox()
        live.attach(capture: capture, samples: samples)
        state.cleanup = {
            capture.stop()
            samples.stopped = true
        }

        // Record first so a slow or failed model download still keeps the meeting.
        try capture.start(
            preferMagSafeListener: preferMagSafeListener,
            recordingURL: recordingURL
        ) { buffer in
            samples.append(TaktAudioResampler.mono16kSamples(from: buffer))
        }
        let kit = try await loadKit()

        var lastPartial = ""
        var lastLanguage: String?
        var heardLanguages: Set<String> = []
        var silentTicks = 0
        var cursor = 0
        let tickSamples = Int(TaktAudioResampler.whisperSampleRate * 1.6)
        let maxWindow = Int(TaktAudioResampler.whisperSampleRate * TaktAudioChunkPlan.liveWindowSeconds)
        let overlap = Int(TaktAudioResampler.whisperSampleRate * TaktAudioChunkPlan.liveOverlapSeconds)

        while !capture.isStopped, !samples.stopped {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled {
                capture.stop()
                samples.stopped = true
            }
            var snapshot = samples.snapshot()
            var liveCursor = cursor
            TaktLiveSampleWindow.trim(
                samples: &snapshot,
                cursor: &liveCursor,
                keepOverlap: overlap,
                maxSamples: Int(TaktAudioResampler.whisperSampleRate * TaktLiveSampleWindow.maxLiveSeconds)
            )
            samples.replace(snapshot)
            cursor = liveCursor
            let available = snapshot.count - cursor
            guard available >= tickSamples else { continue }

            // Always read from the unconsumed prefix. A trailing suffix would
            // drop the opening of an 80-second capture.
            let windowEnd = min(snapshot.count, cursor + maxWindow)
            let window = Array(snapshot[cursor..<windowEnd])
            let energy = TaktAudioResampler.rms(Array(window.suffix(min(tickSamples, window.count))))
            let windowEnergy = TaktAudioResampler.rms(window)
            if energy < 0.012 {
                silentTicks += 1
            } else {
                silentTicks = 0
            }
            if windowEnergy < 0.008 {
                continue
            }

            let heard = try await transcribe(kit: kit, samples: window)
            let text = heard.text
            if let named = TaktTranscriptLanguage.normalized(heard.language) {
                heardLanguages.insert(named)
            }
            let language = TaktTranscriptLanguage.carried(
                detected: heard.language,
                previous: lastLanguage,
                text: text,
                mixedMeeting: heardLanguages.count > 1
            )
            if !text.isEmpty, text != lastPartial {
                lastPartial = text
                lastLanguage = language
                continuation.yield(
                    TaktTranscriptChunk(
                        text: text,
                        isFinal: false,
                        language: language,
                        audioOffset: Double(cursor) / TaktAudioResampler.whisperSampleRate,
                        audioEnd: Double(windowEnd) / TaktAudioResampler.whisperSampleRate
                    )
                )
            }

            let filledWindow = (windowEnd - cursor) >= maxWindow
            let shouldCommit = filledWindow || (silentTicks >= 3 && !text.isEmpty)
            if shouldCommit, !text.isEmpty {
                let windowStart = Double(cursor) / TaktAudioResampler.whisperSampleRate
                let windowDuration = Double(window.count) / TaktAudioResampler.whisperSampleRate
                // The overlapped tail is read again on the next window.
                let commitUntil = filledWindow
                    ? max(0, windowDuration - TaktAudioChunkPlan.liveOverlapSeconds)
                    : windowDuration
                for chunk in heard.chunks(languageFallback: language, windowStart: windowStart) {
                    let local = (chunk.audioOffset ?? windowStart) - windowStart
                    if local <= commitUntil {
                        continuation.yield(chunk)
                    }
                }
                lastPartial = ""
                silentTicks = 0
                cursor = max(cursor, windowEnd - overlap)
            }
        }

        capture.stop()
        let leftover = samples.snapshot()
        if cursor < leftover.count {
            let remaining = Array(leftover[cursor...])
            let chunks = try await transcribeAllChunks(
                kit: kit,
                samples: remaining,
                baseOffset: Double(cursor) / TaktAudioResampler.whisperSampleRate
            )
            for chunk in chunks {
                continuation.yield(chunk)
            }
        } else if !lastPartial.isEmpty {
            continuation.yield(
                TaktTranscriptChunk(
                    text: lastPartial,
                    isFinal: true,
                    language: lastLanguage,
                    audioOffset: Double(cursor) / TaktAudioResampler.whisperSampleRate,
                    audioEnd: Double(leftover.count) / TaktAudioResampler.whisperSampleRate
                )
            )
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
    /// Verbatim decode in the spoken language. Translation into English is never requested.
    /// Language is detected on every window so a meeting can switch languages.
    private static func verbatimOptions(kit: WhisperKit) -> DecodingOptions {
        var options = DecodingOptions(
            task: .transcribe,
            language: nil,
            detectLanguage: true,
            wordTimestamps: true
        )
        let prompt = TaktListenHints.promptText()
        if !prompt.isEmpty, let tokenizer = kit.tokenizer {
            let tokens = tokenizer.encode(text: " " + prompt)
            if !tokens.isEmpty {
                options.promptTokens = Array(tokens.prefix(48))
            }
        }
        return options
    }

    private static func transcribe(
        kit: WhisperKit,
        samples: [Float]
    ) async throws -> HeardWindow {
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: verbatimOptions(kit: kit))
        let text = results
            .map(\.text)
            .joined(separator: " ")
            .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let language = TaktTranscriptLanguage.normalized(results.first?.language)
            ?? TaktSpokenLanguage.detect(in: text)
        let rawSegments = results.flatMap(\.segments)
        let segments = rawSegments.compactMap { segment -> HeardSegment? in
            let piece = segment.text
                .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard TaktWhisperSegmentFilter.keep(text: piece, noSpeechProb: Double(segment.noSpeechProb)) else {
                return nil
            }
            let pieceLanguage = TaktSpokenLanguage.detect(in: piece) ?? language
            let wordTimes = Self.wordBounds(segment)
            return HeardSegment(
                text: piece,
                start: wordTimes.start ?? TimeInterval(segment.start),
                end: wordTimes.end ?? TimeInterval(segment.end),
                language: pieceLanguage,
                confidence: wordTimes.confidence
            )
        }
        if rawSegments.isEmpty {
            return HeardWindow(text: text, language: language, segments: [])
        }
        let kept = segments.map(\.text).joined(separator: " ")
        if kept.isEmpty, TaktWhisperSegmentFilter.keep(text: text, noSpeechProb: 0) {
            return HeardWindow(text: text, language: language, segments: [])
        }
        return HeardWindow(text: kept, language: language, segments: segments)
    }

    /// Walks the recording from the first sample so a long leftover is not
    /// reduced to one trailing model window. Each window keeps its detected language.
    private static func transcribeAllChunks(
        kit: WhisperKit,
        samples: [Float],
        baseOffset: TimeInterval = 0
    ) async throws -> [TaktTranscriptChunk] {
        let ranges = TaktAudioChunkPlan.ranges(
            sampleCount: samples.count,
            sampleRate: TaktAudioResampler.whisperSampleRate,
            windowSeconds: TaktAudioChunkPlan.fileWindowSeconds,
            overlapSeconds: TaktAudioChunkPlan.liveOverlapSeconds
        )
        var chunks: [TaktTranscriptChunk] = []
        for range in ranges {
            let heard = try await transcribe(kit: kit, samples: Array(samples[range]))
            let windowStart = baseOffset + Double(range.lowerBound) / TaktAudioResampler.whisperSampleRate
            chunks.append(contentsOf: heard.chunks(languageFallback: heard.language, windowStart: windowStart))
        }
        return chunks
    }

    /// Re-reads the CAF in bounded windows so an hour-plus meeting is never loaded whole.
    private static func transcribeRecordingFile(
        kit: WhisperKit,
        url: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        let total = TaktMeetingAudioLoader.duration(of: url)
        guard total > 0 else { return [] }
        let windowSeconds = TaktAudioChunkPlan.fileWindowSeconds
        let hop = max(0.1, windowSeconds - TaktAudioChunkPlan.liveOverlapSeconds)
        var chunks: [TaktTranscriptChunk] = []
        var start: TimeInterval = 0
        var keepFrom: TimeInterval = 0
        progress?(0)
        while start < total {
            let window = TaktMeetingAudioLoader.mono16kSamples(
                from: url,
                start: start,
                duration: windowSeconds
            )
            if window.isEmpty { break }
            let heard = try await transcribe(kit: kit, samples: window)
            let isLast = start + windowSeconds >= total
            let keepUntil = isLast ? total + 1 : start + hop
            for chunk in heard.chunks(languageFallback: heard.language, windowStart: start) {
                let offset = chunk.audioOffset ?? start
                if offset + 0.02 >= keepFrom, offset < keepUntil {
                    chunks.append(chunk)
                }
            }
            progress?(min(1, (start + windowSeconds) / total))
            if isLast { break }
            keepFrom = start + hop
            start += hop
        }
        progress?(1)
        return chunks
    }
    #endif
}

/// Drops silence hallucinations without throwing away a real spoken window.
enum TaktWhisperSegmentFilter {
    static func keep(text: String, noSpeechProb: Double) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == "[BLANK_AUDIO]" { return false }
        let words = trimmed.split { !$0.isLetter && !$0.isNumber }
        if noSpeechProb >= 0.6, words.count <= 2 {
            return false
        }
        return true
    }
}

private struct HeardSegment {
    var text: String
    var start: TimeInterval
    var end: TimeInterval
    var language: String?
    var confidence: Double?
}

private struct HeardWindow {
    var text: String
    var language: String?
    var segments: [HeardSegment]

    func chunks(languageFallback: String?, windowStart: TimeInterval) -> [TaktTranscriptChunk] {
        if segments.isEmpty {
            guard !text.isEmpty else { return [] }
            return [
                TaktTranscriptChunk(
                    text: text,
                    isFinal: true,
                    language: languageFallback,
                    audioOffset: windowStart,
                    audioEnd: windowStart
                )
            ]
        }
        return segments.map { segment in
            TaktTranscriptChunk(
                text: segment.text,
                isFinal: true,
                language: segment.language ?? languageFallback,
                audioOffset: windowStart + max(0, segment.start),
                audioEnd: windowStart + max(segment.start, segment.end),
                confidence: segment.confidence
            )
        }
    }
}

#if canImport(WhisperKit)
extension TaktWhisperKitTranscriber {
    /// Word timestamps bound the line. The sentence stays one chunk.
    static func wordBounds(_ segment: TranscriptionSegment) -> (start: TimeInterval?, end: TimeInterval?, confidence: Double?) {
        let words = segment.words ?? []
        guard let first = words.first, let last = words.last else {
            return (nil, nil, nil)
        }
        let probabilities = words.compactMap { word -> Double? in
            Double(word.probability)
        }
        let confidence = probabilities.isEmpty ? nil : probabilities.reduce(0, +) / Double(probabilities.count)
        return (TimeInterval(first.start), TimeInterval(last.end), confidence)
    }
}
#endif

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

    func replace(_ next: [Float]) {
        lock.lock()
        samples = next
        lock.unlock()
    }
}

private final class WhisperLiveBox: @unchecked Sendable {
    private let lock = NSLock()
    private var capture: TaktLiveAudioCapture?
    private var samples: SampleBox?

    func attach(capture: TaktLiveAudioCapture, samples: SampleBox) {
        lock.lock()
        self.capture = capture
        self.samples = samples
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        let capture = self.capture
        let samples = self.samples
        lock.unlock()
        capture?.stop()
        samples?.stopped = true
    }
}
