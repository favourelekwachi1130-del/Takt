import AVFoundation
import CoreMedia
import Foundation

#if canImport(SoundAnalysis)
import SoundAnalysis
#endif

/// Live meeting sound sense. Reads the same 16 kHz tap as transcription.
/// Voice and music raise an on-screen notice as soon as the frames support it.
/// Laughter, coughs, screams, and similar sounds are stored on the meeting.
final class TaktMeetingVoiceSense: @unchecked Sendable {
    static let shared = TaktMeetingVoiceSense()

    private let lock = NSLock()
    private var active = false
    private var pending: [Float] = []
    private var hop: [Float] = []
    private var capturedCount = 0
    private var events: [TaktCapturedSound] = []
    private var activeSounds: [TaktHeardSound] = []
    private var notice: String?
    private var lastKind: TaktHeardSound?
    private var lastKindAt: TimeInterval = 0
    private var voicedHold = 0
    private var onUpdate: (@Sendable (TaktVoiceSenseSnapshot) -> Void)?
    private let analysisQueue = DispatchQueue(label: "takt.meeting.voice-sense")

    #if canImport(SoundAnalysis)
    private var streamAnalyzer: SNAudioStreamAnalyzer?
    private var classifyRequest: SNClassifySoundRequest?
    private let observer = TaktSoundAnalysisObserver()
    private var analysisFormat: AVAudioFormat?
    private var analysisFramePosition: AVAudioFramePosition = 0
    #endif

    func setUpdateHandler(_ handler: (@Sendable (TaktVoiceSenseSnapshot) -> Void)?) {
        lock.lock()
        onUpdate = handler
        lock.unlock()
    }

    func start() {
        lock.lock()
        active = true
        pending.removeAll(keepingCapacity: true)
        hop.removeAll(keepingCapacity: true)
        capturedCount = 0
        events.removeAll()
        activeSounds.removeAll()
        notice = nil
        lastKind = nil
        lastKindAt = 0
        voicedHold = 0
        lock.unlock()
        startSoundAnalysis()
        publish()
    }

    func stop() -> [TaktCapturedSound] {
        analysisQueue.sync { }
        stopSoundAnalysis()
        lock.lock()
        active = false
        let finished = events
        pending.removeAll()
        hop.removeAll()
        activeSounds.removeAll()
        notice = nil
        lock.unlock()
        publish()
        return finished
    }

    func snapshot() -> TaktVoiceSenseSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return TaktVoiceSenseSnapshot(
            notice: notice,
            active: activeSounds,
            events: events,
            voiceActive: activeSounds.contains(where: \.isVoiceFamily)
        )
    }

    func ingest(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        analysisQueue.async { [weak self] in
            self?.ingestNow(samples)
        }
    }

    private func ingestNow(_ samples: [Float]) {
        lock.lock()
        let running = active
        lock.unlock()
        guard running else { return }

        ingestSoundAnalysis(samples)

        lock.lock()
        hop.append(contentsOf: samples)
        capturedCount += samples.count
        var windows: [[Float]] = []
        while hop.count >= TaktVoiceAnalyzer.frameLength {
            let frame = Array(hop.prefix(TaktVoiceAnalyzer.frameLength))
            hop.removeFirst(TaktVoiceAnalyzer.hopLength)
            pending.append(contentsOf: frame.suffix(TaktVoiceAnalyzer.hopLength))
            if pending.count > TaktVoiceAnalyzer.frameLength * 12 {
                pending.removeFirst(pending.count - TaktVoiceAnalyzer.frameLength * 12)
            }
            windows.append(pending)
        }
        lock.unlock()

        for window in windows {
            considerDSP(window)
        }
    }

    /// Apple classifier results. DSP still owns the first voice notice.
    func considerClassifier(identifier: String, confidence: Double, duration: TimeInterval) {
        guard confidence >= 0.45, let kind = TaktSoundIdentifierMap.sound(for: identifier) else { return }
        record(kind: kind, confidence: confidence, duration: max(duration, 0.2), source: .classifier)
    }

    private func considerDSP(_ window: [Float]) {
        let frames = TaktVoiceAnalyzer.frames(in: window)
        guard let latest = frames.last else { return }

        lock.lock()
        if latest.rms >= TaktVoiceAnalyzer.voiceRMS,
           latest.harmonicity >= 0.28,
           let f0 = latest.f0,
           f0 >= 70, f0 <= 450 {
            voicedHold += 1
        } else if latest.rms < TaktVoiceAnalyzer.silenceRMS {
            voicedHold = 0
        }
        let hold = voicedHold
        lock.unlock()

        if hold >= TaktVoiceAnalyzer.voiceHoldFrames {
            record(kind: .voice, confidence: min(0.55 + latest.harmonicity * 0.4, 0.95), duration: 0.08, source: .dsp)
        }

        if window.count >= TaktVoiceAnalyzer.frameLength * 6,
           let kind = TaktVoiceAnalyzer.classify(frames: frames) {
            record(kind: kind, confidence: 0.62, duration: Double(window.count) / TaktVoiceAnalyzer.sampleRate, source: .dsp)
        }
    }

    private enum Source {
        case dsp
        case classifier
    }

    private func record(kind: TaktHeardSound, confidence: Double, duration: TimeInterval, source: Source) {
        _ = source
        lock.lock()
        guard active else {
            lock.unlock()
            return
        }
        let now = Double(capturedCount) / TaktVoiceAnalyzer.sampleRate
        if lastKind == kind, now - lastKindAt < 0.7 {
            lastKindAt = now
            if !activeSounds.contains(kind) {
                activeSounds.append(kind)
            }
            notice = kind.liveNotice
            lock.unlock()
            publish()
            return
        }

        lastKind = kind
        lastKindAt = now
        activeSounds = [kind]
        notice = kind.liveNotice
        if kind != .voice {
            events.append(
                TaktCapturedSound(
                    kind: kind,
                    startedAt: max(0, now - duration),
                    duration: duration,
                    confidence: confidence
                )
            )
        } else if events.last?.kind != .voice {
            events.append(
                TaktCapturedSound(
                    kind: .voice,
                    startedAt: max(0, now - duration),
                    duration: duration,
                    confidence: confidence
                )
            )
        }
        lock.unlock()
        publish()
    }

    private func publish() {
        let snapshot = snapshot()
        lock.lock()
        let handler = onUpdate
        lock.unlock()
        handler?(snapshot)
    }

    private func startSoundAnalysis() {
        #if canImport(SoundAnalysis)
        observer.owner = self
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: TaktVoiceAnalyzer.sampleRate,
            channels: 1,
            interleaved: false
        ) else { return }
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 1.0, preferredTimescale: 16_000)
            request.overlapFactor = 0.5
            let analyzer = SNAudioStreamAnalyzer(format: format)
            try analyzer.add(request, withObserver: observer)
            lock.lock()
            analysisFormat = format
            classifyRequest = request
            streamAnalyzer = analyzer
            analysisFramePosition = 0
            lock.unlock()
        } catch {
            lock.lock()
            streamAnalyzer = nil
            classifyRequest = nil
            analysisFormat = nil
            lock.unlock()
        }
        #endif
    }

    private func stopSoundAnalysis() {
        #if canImport(SoundAnalysis)
        lock.lock()
        let analyzer = streamAnalyzer
        streamAnalyzer = nil
        classifyRequest = nil
        analysisFormat = nil
        lock.unlock()
        analyzer?.removeAllRequests()
        observer.owner = nil
        #endif
    }

    private func ingestSoundAnalysis(_ samples: [Float]) {
        #if canImport(SoundAnalysis)
        lock.lock()
        let analyzer = streamAnalyzer
        let format = analysisFormat
        var position = analysisFramePosition
        lock.unlock()
        guard let analyzer, let format else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let destination = buffer.floatChannelData?[0], let base = source.baseAddress else { return }
            destination.update(from: base, count: samples.count)
        }
        analyzer.analyze(buffer, atAudioFramePosition: position)
        position += AVAudioFramePosition(samples.count)
        lock.lock()
        analysisFramePosition = position
        lock.unlock()
        #endif
    }
}

#if canImport(SoundAnalysis)
private final class TaktSoundAnalysisObserver: NSObject, SNResultsObserving {
    weak var owner: TaktMeetingVoiceSense?

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let classification = result as? SNClassificationResult else { return }
        let ranked = classification.classifications.prefix(4)
        for item in ranked where item.confidence >= 0.45 {
            owner?.considerClassifier(
                identifier: item.identifier,
                confidence: item.confidence,
                duration: 0.5
            )
        }
    }
}
#endif
