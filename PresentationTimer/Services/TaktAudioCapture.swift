import AVFoundation
import Foundation
import Speech

/// Shared microphone capture for local ASR engines. Owns the audio session,
/// MagSafe input preference, and optional meeting CAF writer. Meeting audio
/// stays in the on-device file; nothing here uploads samples.
final class TaktLiveAudioCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var audioEngine: AVAudioEngine?
    private var writer: TaktMeetingAudioWriter?
    private var stopped = false

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func start(
        preferMagSafeListener: Bool,
        recordingURL: URL?,
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) throws {
        lock.lock()
        stopped = false
        lock.unlock()

        let audioEngine = AVAudioEngine()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        if preferMagSafeListener {
            try TaktMagSafeListener.preferListenerInput(session: session)
        }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        if let recordingURL {
            writer = try TaktMeetingAudioWriter(url: recordingURL, format: format)
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, !self.isStopped else { return }
            self.writer?.append(buffer)
            if let copy = TaktPCMBufferCopy.copy(buffer) {
                TaktMeetingSampleStore.shared.append(copy)
                onBuffer(copy)
            }
        }
        audioEngine.prepare()
        try audioEngine.start()
        self.audioEngine = audioEngine
    }

    func stop() {
        lock.lock()
        stopped = true
        let engine = audioEngine
        audioEngine = nil
        let writer = self.writer
        self.writer = nil
        lock.unlock()

        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        writer?.close()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

enum TaktPCMBufferCopy {
    /// The tap reuses its buffer after the callback returns, so local engines
    /// must copy samples before hopping off the audio thread.
    static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameCapacity) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        if let source = buffer.floatChannelData, let destination = copy.floatChannelData {
            for channel in 0..<channels {
                destination[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        if let source = buffer.int16ChannelData, let destination = copy.int16ChannelData {
            for channel in 0..<channels {
                destination[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        if let source = buffer.int32ChannelData, let destination = copy.int32ChannelData {
            for channel in 0..<channels {
                destination[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        return nil
    }
}

enum TaktAudioResampler {
    static let whisperSampleRate: Double = 16_000

    /// Converts a copied tap buffer to 16 kHz mono Float32 samples for WhisperKit.
    static func mono16kSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        let inputFormat = buffer.format
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: whisperSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            return []
        }

        if inputFormat.sampleRate == whisperSampleRate,
           inputFormat.channelCount == 1,
           inputFormat.commonFormat == .pcmFormatFloat32,
           let channel = buffer.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return []
        }
        let ratio = whisperSampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up) + 32)
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return []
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
        guard status != .error, let channel = output.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return sqrt(sum / Float(samples.count))
    }
}

enum TaktSpeechPermissions {
    static func requestMicrophone() async throws {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { throw TaktTranscriberError.microphoneDenied }
    }

    static func requestAppleSpeech() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw TaktTranscriberError.speechRecognitionDenied
        }
    }
}
