import AudioToolbox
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
        TaktMeetingVoiceSense.shared.ingest(chunk)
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
    static let diarizationOverlapSeconds: TimeInterval = 4
    /// Meetings up to this length are clustered in one pass.
    static let fullDiarizationSeconds: TimeInterval = 15 * 60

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

    /// Duration including a resume sidecar that has not been merged yet.
    static func durationIncludingResumeSidecar(of url: URL) -> TimeInterval {
        duration(of: url) + duration(of: resumeSidecarURL(for: url))
    }

    static func resumeSidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("resume.caf")
    }

    /// Merges a resume sidecar onto the meeting CAF without loading the whole file.
    static func mergeResumeSidecarIfNeeded(onto url: URL) {
        let sidecar = resumeSidecarURL(for: url)
        guard FileManager.default.fileExists(atPath: sidecar.path) else { return }
        do {
            try appendRecording(from: sidecar, onto: url)
            try FileManager.default.removeItem(at: sidecar)
            TaktMeetingFileProtection.protectRecordingAudio(at: url)
        } catch {
            // Keep the sidecar so a later Stop can try the merge again.
        }
    }

    /// Appends `source` onto `destination` in bounded windows. Creates destination if needed.
    static func appendRecording(from source: URL, onto destination: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let sourceFile = try AVAudioFile(forReading: source)
        let format = sourceFile.processingFormat
        if !FileManager.default.fileExists(atPath: destination.path)
            || duration(of: destination) <= 0 {
            try FileManager.default.copyItem(at: source, to: destination)
            return
        }
        var extFile: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(destination as CFURL, &extFile) == noErr, let extFile else {
            throw TaktListenError.alreadyListening
        }
        defer { ExtAudioFileDispose(extFile) }
        var client = format.streamDescription.pointee
        guard ExtAudioFileSetProperty(
            extFile,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client
        ) == noErr else {
            throw TaktListenError.alreadyListening
        }
        var frames: Int64 = 0
        var size = UInt32(MemoryLayout<Int64>.size)
        guard ExtAudioFileGetProperty(
            extFile,
            kExtAudioFileProperty_FileLengthFrames,
            &size,
            &frames
        ) == noErr, ExtAudioFileSeek(extFile, frames) == noErr else {
            throw TaktListenError.alreadyListening
        }
        let window: AVAudioFrameCount = 4_096
        while sourceFile.framePosition < sourceFile.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: window) else { break }
            let remaining = AVAudioFrameCount(sourceFile.length - sourceFile.framePosition)
            try sourceFile.read(into: buffer, frameCount: min(window, remaining))
            if buffer.frameLength == 0 { break }
            ExtAudioFileWrite(extFile, buffer.frameLength, buffer.audioBufferList)
        }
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
