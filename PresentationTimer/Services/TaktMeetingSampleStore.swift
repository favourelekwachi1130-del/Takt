import AVFoundation
import Foundation

/// In-memory 16 kHz mono samples for the active meeting only. Capture stays on
/// the existing mic tap; this store never opens a second microphone. Samples
/// are dropped when listening stops. The CAF file remains the durable copy.
final class TaktMeetingSampleStore: @unchecked Sendable {
    static let shared = TaktMeetingSampleStore()

    private let lock = NSLock()
    private var samples: [Float] = []
    private var active = false
    /// Cap live RAM: about 45 minutes at 16 kHz Float32 (~173 MB). Longer
    /// meetings still diarize from the on-device CAF after stop.
    private let maxSamples = Int(TaktAudioResampler.whisperSampleRate * 45 * 60)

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

    func start() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        active = true
        lock.unlock()
    }

    func stop() {
        lock.lock()
        active = false
        samples.removeAll(keepingCapacity: false)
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
            samples.removeFirst(samples.count - maxSamples)
        }
    }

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
            return (samples, 0)
        }
        let start = samples.count - want
        return (Array(samples.suffix(want)), Double(start) / rate)
    }
}

enum TaktMeetingAudioLoader {
    /// Reads the meeting CAF on-device and resamples to 16 kHz mono. Nothing is uploaded.
    static func mono16kSamples(from url: URL) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return []
        }
        do {
            try file.read(into: buffer)
        } catch {
            return []
        }
        return TaktAudioResampler.mono16kSamples(from: buffer)
    }
}
