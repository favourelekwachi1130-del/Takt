import AVFoundation
import CoreMedia
import Foundation
import Speech

/// iOS 26 SpeechAnalyzer runtime checks. Older systems compile this as unavailable.
enum TaktSpeechAnalyzerRuntime {
    static func isAvailable(locale: Locale) -> Bool {
        if #available(iOS 26.0, *) {
            _ = locale
            return true
        }
        return false
    }
}

/// On-device SpeechAnalyzer transcription. Capture stays on Takt's tap so
/// MagSafe routing and the CAF writer stay under Takt's control. Silence stays
/// in the recording. SpeechDetector is a hint only.
final class TaktSpeechAnalyzerTranscriber: TaktSpeechTranscribing, @unchecked Sendable {
    private let locale: Locale
    private let live = AnalyzerLiveBox()

    init(locale: Locale = .current) {
        self.locale = locale
    }

    func requestStop() {
        live.requestStop()
    }

    func prepareModels() async throws {
        guard #available(iOS 26.0, *) else {
            throw TaktTranscriberError.localModelsUnavailable
        }
        try await TaktSpeechAnalyzerSession.installAssets(locale: locale)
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
        guard #available(iOS 26.0, *) else {
            throw TaktTranscriberError.localModelsUnavailable
        }
        return try await TaktSpeechAnalyzerSession.transcribeFile(
            url: url,
            locale: locale,
            progress: progress
        )
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            let state = AnalyzerStreamState()
            state.task = Task {
                do {
                    guard #available(iOS 26.0, *) else {
                        throw TaktTranscriberError.localModelsUnavailable
                    }
                    try await TaktSpeechAnalyzerSession.runLive(
                        preferMagSafeListener: preferMagSafeListener,
                        recordingURL: recordingURL,
                        locale: locale,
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

extension TaktSpeechAnalyzerTranscriber: TaktSpeechModelPreparing {}

@available(iOS 26.0, *)
enum TaktSpeechAnalyzerSession {
    static func canRun(locale: Locale) async -> Bool {
        if SpeechTranscriber.isAvailable,
           await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil {
            return true
        }
        return await DictationTranscriber.supportedLocale(equivalentTo: locale) != nil
    }

    static func installAssets(locale: Locale) async throws {
        TaktListenStatusRelay.post("Preparing listening…")
        guard await canRun(locale: locale) else {
            throw TaktTranscriberError.localModelsUnavailable
        }
        let module = try await makeModule(locale: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module.speechModule]) {
            try await request.downloadAndInstall()
        }
        TaktListenStatusRelay.post("Listening.")
    }

    static func transcribeFile(
        url: URL,
        locale: Locale,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> [TaktTranscriptChunk] {
        progress?(0)
        let lanes = await candidateLocales(preferred: locale)
        var results: [TaktLocaleLaneResult] = []
        var chunksByLocale: [String: [TaktTranscriptChunk]] = [:]
        for (index, lane) in lanes.enumerated() {
            let chunks = try await transcribeFileOnce(url: url, locale: lane)
            chunksByLocale[lane.identifier] = chunks
            let text = chunks.map(\.text).joined(separator: " ")
            let confidence = meanConfidence(chunks)
            results.append(
                TaktLocaleLaneResult(
                    localeIdentifier: lane.identifier,
                    text: text,
                    meanConfidence: confidence
                )
            )
            progress?(Double(index + 1) / Double(max(lanes.count, 1)))
            if let winner = TaktLocaleLane.winner(from: results),
               winner.localeIdentifier == lane.identifier,
               (winner.meanConfidence ?? 0) >= 0.7 {
                break
            }
        }
        progress?(1)
        guard let winner = TaktLocaleLane.winner(from: results) else { return [] }
        return chunksByLocale[winner.localeIdentifier] ?? []
    }

    static func runLive(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        locale: Locale,
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation,
        state: AnalyzerStreamState,
        live: AnalyzerLiveBox
    ) async throws {
        try await TaktSpeechPermissions.requestMicrophone()
        try await TaktSpeechPermissions.requestAppleSpeech()
        try await installAssets(locale: locale)

        let module = try await makeModule(locale: locale)
        let detector = SpeechDetector()
        let modules: [any SpeechModule] = [detector, module.speechModule]
        let analyzer = SpeechAnalyzer(modules: modules)
        let context = AnalysisContext()
        let hints = TaktListenHints.terms
        if !hints.isEmpty {
            context.contextualStrings = [.general: hints]
        }
        try await analyzer.setContext(context)

        let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.speechModule])
        try await analyzer.prepareToAnalyze(in: analyzerFormat)

        let capture = TaktLiveAudioCapture()
        live.attach(capture)
        state.cleanup = { capture.stop() }

        let audioBox = AnalyzerBufferStream()
        try capture.start(
            preferMagSafeListener: preferMagSafeListener,
            recordingURL: recordingURL
        ) { buffer in
            audioBox.yield(buffer)
        }

        let (inputSequence, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let consume = Task {
            try await module.consumeResults(continuation: continuation)
        }
        let hintsTask = Task {
            await consumeDetectorHints(detector)
        }

        let analyze = Task {
            try await analyzer.analyzeSequence(inputSequence)
        }

        var converter: AVAudioConverter?
        var elapsed: TimeInterval = 0
        let feeder = Task {
            for await buffer in audioBox.stream {
                if Task.isCancelled { break }
                let converted: AVAudioPCMBuffer
                if let analyzerFormat, buffer.format != analyzerFormat {
                    if converter == nil {
                        converter = AVAudioConverter(from: buffer.format, to: analyzerFormat)
                    }
                    guard let next = convert(buffer, with: converter, to: analyzerFormat) else { continue }
                    converted = next
                } else {
                    converted = buffer
                }
                let start = CMTime(seconds: elapsed, preferredTimescale: 1_000)
                inputBuilder.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
                elapsed += Double(converted.frameLength) / converted.format.sampleRate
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

        inputBuilder.finish()
        let lastSample = try await analyze.value
        if let lastSample {
            try await analyzer.finalizeAndFinish(through: lastSample)
        } else {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        // Wait for finalized phrases. Cancelling here would drop the last line.
        _ = try? await consume.value
        hintsTask.cancel()
        capture.stop()
    }

    private static func transcribeFileOnce(url: URL, locale: Locale) async throws -> [TaktTranscriptChunk] {
        try await installAssets(locale: locale)
        let module = try await makeModule(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [module.speechModule])
        let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.speechModule])
        try await analyzer.prepareToAnalyze(in: analyzerFormat)
        let context = AnalysisContext()
        let hints = TaktListenHints.terms
        if !hints.isEmpty {
            context.contextualStrings = [.general: hints]
        }
        try await analyzer.setContext(context)

        let collector = ChunkCollector()
        let consume = Task {
            try await module.collectResults(into: collector)
        }
        let file = try AVAudioFile(forReading: url)
        let lastSample = try await analyzer.analyzeSequence(from: file)
        if let lastSample {
            try await analyzer.finalizeAndFinish(through: lastSample)
        } else {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        _ = try? await consume.value
        return collector.chunks
    }

    private static func candidateLocales(preferred: Locale) async -> [Locale] {
        var locales: [Locale] = []
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: preferred) {
            locales.append(match)
        } else if let match = await DictationTranscriber.supportedLocale(equivalentTo: preferred) {
            locales.append(match)
        } else {
            locales.append(preferred)
        }
        // One extra supported lane, tried only after the preferred lane, so a
        // wrong-language result cannot win just because it returned text.
        let extras = await SpeechTranscriber.supportedLocales
        if let alternate = extras.first(where: { extra in
            extra.identifier != locales.first?.identifier
                && extra.language.languageCode != preferred.language.languageCode
        }) {
            locales.append(alternate)
        }
        return locales
    }

    private static func makeModule(locale: Locale) async throws -> AnalyzerModuleBox {
        if SpeechTranscriber.isAvailable,
           let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = SpeechTranscriber(
                locale: supported,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
            return .speech(transcriber)
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = DictationTranscriber(
                locale: supported,
                contentHints: [],
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
            return .dictation(transcriber)
        }
        throw TaktTranscriberError.localModelsUnavailable
    }

    private static func meanConfidence(_ chunks: [TaktTranscriptChunk]) -> Double? {
        let values = chunks.compactMap(\.confidence)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func consumeDetectorHints(_ detector: SpeechDetector) async {
        do {
            for try await _ in detector.results {
                if Task.isCancelled { break }
                // Hint only. CAF capture already stored the same buffers, including silence.
            }
        } catch {
            return
        }
    }

    private static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter?,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up) + 32)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error else { return nil }
        return output
    }
}

@available(iOS 26.0, *)
private enum AnalyzerModuleBox {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var speechModule: any SpeechModule {
        switch self {
        case .speech(let module): return module
        case .dictation(let module): return module
        }
    }

    func consumeResults(
        continuation: AsyncThrowingStream<TaktTranscriptChunk, Error>.Continuation
    ) async throws {
        switch self {
        case .speech(let module):
            for try await result in module.results {
                continuation.yield(Self.chunk(from: result.text, range: result.range, isFinal: result.isFinal))
            }
        case .dictation(let module):
            for try await result in module.results {
                continuation.yield(Self.chunk(from: result.text, range: result.range, isFinal: result.isFinal))
            }
        }
    }

    func collectResults(into collector: ChunkCollector) async throws {
        switch self {
        case .speech(let module):
            for try await result in module.results where result.isFinal {
                collector.append(Self.chunk(from: result.text, range: result.range, isFinal: true))
            }
        case .dictation(let module):
            for try await result in module.results where result.isFinal {
                collector.append(Self.chunk(from: result.text, range: result.range, isFinal: true))
            }
        }
    }

    static func chunk(from text: AttributedString, range: CMTimeRange, isFinal: Bool) -> TaktTranscriptChunk {
        let plain = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        var start = range.start.seconds
        var end = range.end.seconds
        var confidences: [Double] = []
        for run in text.runs {
            if let time = run.audioTimeRange ?? run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] {
                start = min(start.isFinite ? start : time.start.seconds, time.start.seconds)
                end = max(end.isFinite ? end : time.end.seconds, time.end.seconds)
            }
            if let confidence = run.transcriptionConfidence ?? run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] {
                confidences.append(Double(confidence))
            }
        }
        if !start.isFinite { start = 0 }
        if !end.isFinite { end = start }
        let confidence = confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
        return TaktTranscriptChunk(
            text: plain,
            isFinal: isFinal,
            language: nil,
            audioOffset: start,
            audioEnd: end,
            confidence: confidence
        )
    }
}

private final class ChunkCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [TaktTranscriptChunk] = []

    var chunks: [TaktTranscriptChunk] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ chunk: TaktTranscriptChunk) {
        lock.lock()
        stored.append(chunk)
        lock.unlock()
    }
}

private final class AnalyzerBufferStream: @unchecked Sendable {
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

final class AnalyzerStreamState: @unchecked Sendable {
    var task: Task<Void, Never>?
    var cleanup: (() -> Void)?
}

final class AnalyzerLiveBox: @unchecked Sendable {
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
