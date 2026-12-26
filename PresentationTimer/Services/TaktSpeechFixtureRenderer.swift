import AVFoundation
import Foundation

/// Renders known scripts with on-device Apple voices so the listener can be
/// scored against a transcript we already know. Audio stays in a temp CAF.
enum TaktSpeechFixtureRenderer {
    struct VoicePick: Equatable {
        var identifier: String
        var language: String
        var name: String
    }

    static func availableVoices() -> [VoicePick] {
        AVSpeechSynthesisVoice.speechVoices().map {
            VoicePick(identifier: $0.identifier, language: $0.language, name: $0.name)
        }
    }

    static func distinctEnglishVoices(limit: Int = 4) -> [VoicePick] {
        let english = availableVoices().filter { $0.language.lowercased().hasPrefix("en") }
        var seen: Set<String> = []
        var picks: [VoicePick] = []
        for voice in english {
            let key = voice.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            picks.append(voice)
            if picks.count == limit { break }
        }
        return picks
    }

    static func render(
        text: String,
        voiceIdentifier: String?,
        rate: Float = AVSpeechUtteranceDefaultSpeechRate,
        pitch: Float = 1.0
    ) async throws -> [Float] {
        let utterance = AVSpeechUtterance(string: text)
        if let voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        }
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        return try await write(utterance)
    }

    static func writeCAF(_ samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: TaktAudioResampler.whisperSampleRate,
            channels: 1,
            interleaved: false
        ),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))),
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

    private static func write(_ utterance: AVSpeechUtterance) async throws -> [Float] {
        try await withCheckedThrowingContinuation { continuation in
            let box = WriteBox()
            box.synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    box.finish(continuation)
                    return
                }
                box.samples.append(contentsOf: TaktAudioResampler.mono16kSamples(from: pcm))
            }
            box.retainUntilFinished = box
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                box.finish(continuation, fallback: box.samples)
            }
        }
    }
}

private final class WriteBox: @unchecked Sendable {
    let synthesizer = AVSpeechSynthesizer()
    var samples: [Float] = []
    var retainUntilFinished: WriteBox?
    private let lock = NSLock()
    private var finished = false

    func finish(_ continuation: CheckedContinuation<[Float], Error>, fallback: [Float]? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        retainUntilFinished = nil
        continuation.resume(returning: fallback ?? samples)
    }
}
