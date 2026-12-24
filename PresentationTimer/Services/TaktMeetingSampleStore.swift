import AVFoundation
import Foundation

/// In-memory 16 kHz mono samples for the active meeting only. Capture stays on
/// the existing mic tap; this store never opens a second microphone. Live RAM
/// keeps a short window for diarization. The CAF file remains the durable copy
/// of the whole meeting, including the opening.
final class TaktMeetingSampleStore: @unchecked Sendable {
    static let shared = TaktMeetingSampleStore()

    /// Live diarization only needs a recent window. Longer meetings read the CAF.
    static let liveWindowSeconds: TimeInterval = 30

    private let lock = NSLock()
    private var samples: [Float] = []
    private var droppedSamples = 0
    private var active = false
    private let maxSamples: Int

    init(liveWindowSeconds: TimeInterval = TaktMeetingSampleStore.liveWindowSeconds) {
        maxSamples = max(1, Int(TaktAudioResampler.whisperSampleRate * liveWindowSeconds))
    }

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    var sampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return samples.count
    }

    /// Samples captured since `start()`, including those dropped from RAM.
    var capturedSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return droppedSamples + samples.count
    }

    var capturedDuration: TimeInterval {
        Double(capturedSampleCount) / TaktAudioResampler.whisperSampleRate
    }

    func start() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        droppedSamples = 0
        active = true
        lock.unlock()
    }

    func stop() {
        lock.lock()
        active = false
        samples.removeAll(keepingCapacity: false)
        droppedSamples = 0
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let running = active
        lock.unlock()
        guard running else { return }
        append(TaktAudioResampler.mono16kSamples(from: buffer))
    }

    func append(_ chunk: [Float]) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard active else { return }
        samples.append(contentsOf: chunk)
        if samples.count > maxSamples {
            let drop = samples.count - maxSamples
            samples.removeFirst(drop)
            droppedSamples += drop
        }
    }

    /// Live window only. Callers that need the whole meeting must read the CAF.
    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    func snapshotSuffix(seconds: TimeInterval) -> (samples: [Float], startOffset: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        let rate = TaktAudioResampler.whisperSampleRate
        let want = max(1, Int(seconds * rate))
        if samples.count <= want {
            return (samples, Double(droppedSamples) / rate)
        }
        let startInBuffer = samples.count - want
        let absoluteStart = droppedSamples + startInBuffer
        return (Array(samples.suffix(want)), Double(absoluteStart) / rate)
    }
}

enum TaktMeetingAudioLoader {
    static let diarizationWindowSeconds: TimeInterval = 30
    static let diarizationOverlapSeconds: TimeInterval = 1.5

    /// Duration of the on-device CAF. Zero when the file cannot be read.
    static func duration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        let rate = file.processingFormat.sampleRate
        guard rate > 0 else { return 0 }
        return Double(file.length) / rate
    }

    /// Reads the meeting CAF on-device and resamples to 16 kHz mono. Nothing is uploaded.
    /// Long files should use `forEachWindow` so the whole recording is never held in RAM.
    static func mono16kSamples(from url: URL) -> [Float] {
        mono16kSamples(from: url, start: 0, duration: duration(of: url))
    }

    /// Reads one time range from the CAF and resamples to 16 kHz mono.
    static func mono16kSamples(from url: URL, start: TimeInterval, duration: TimeInterval) -> [Float] {
        guard duration > 0, let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0 else { return [] }
        let startFrame = AVAudioFramePosition(max(0, start) * rate)
        guard startFrame < file.length else { return [] }
        file.framePosition = startFrame
        let want = AVAudioFrameCount(min(Double(file.length - startFrame), max(1, duration * rate)))
        guard want > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: want) else {
            return []
        }
        do {
            try file.read(into: buffer, frameCount: want)
        } catch {
            return []
        }
        return TaktAudioResampler.mono16kSamples(from: buffer)
    }

    /// Walks the recording from the first sample in bounded windows.
    static func forEachWindow(
        of url: URL,
        windowSeconds: TimeInterval,
        overlapSeconds: TimeInterval = 0,
        body: (_ start: TimeInterval, _ samples: [Float]) -> Void
    ) {
        let total = duration(of: url)
        guard total > 0, windowSeconds > 0 else { return }
        let hop = max(0.1, windowSeconds - max(0, overlapSeconds))
        var start: TimeInterval = 0
        while start < total {
            let samples = mono16kSamples(from: url, start: start, duration: windowSeconds)
            if samples.isEmpty { break }
            body(start, samples)
            if start + windowSeconds >= total { break }
            start += hop
        }
    }
}
