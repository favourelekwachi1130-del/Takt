import Foundation

#if canImport(FluidAudio)
import FluidAudio
#endif
#if canImport(SpeakerKit)
import SpeakerKit
#endif

/// On-device speaker clustering for meetings. Produces anonymous timed spans
/// only. Known-speaker identification is never used.
protocol TaktMeetingDiarizing: Sendable {
    /// True when a local diarization model loaded. False means pause-based turns.
    func prepare() async -> Bool
    func diarize(samples: [Float]) async -> [TaktTimedSpeaker]
}

struct TaktNoOpMeetingDiarizer: TaktMeetingDiarizing {
    func prepare() async -> Bool { false }
    func diarize(samples: [Float]) async -> [TaktTimedSpeaker] { [] }
}

/// Tries a local FluidAudio diarizer, then SpeakerKit. Missing models fall
/// back to pause-based turns. Meeting audio never leaves the device.
final class TaktOnDeviceMeetingDiarizer: TaktMeetingDiarizing, @unchecked Sendable {
    private let lock = NSLock()
    private var backend: Backend = .none

    private enum Backend {
        case none
        case fluidAudio
        case speakerKit
    }

    func prepare() async -> Bool {
        if await prepareFluidAudio() {
            setBackend(.fluidAudio)
            return true
        }
        if await prepareSpeakerKit() {
            setBackend(.speakerKit)
            return true
        }
        setBackend(.none)
        return false
    }

    func diarize(samples: [Float]) async -> [TaktTimedSpeaker] {
        guard samples.count >= Int(TaktAudioResampler.whisperSampleRate * 0.4) else { return [] }
        switch currentBackend() {
        case .fluidAudio:
            return diarizeWithFluidAudio(samples)
        case .speakerKit:
            return await diarizeWithSpeakerKit(samples)
        case .none:
            return []
        }
    }

    private func currentBackend() -> Backend {
        lock.lock()
        defer { lock.unlock() }
        return backend
    }

    private func setBackend(_ backend: Backend) {
        lock.lock()
        self.backend = backend
        lock.unlock()
    }

    private func prepareFluidAudio() async -> Bool {
        #if canImport(FluidAudio)
        do {
            let models = try await DiarizerModels.downloadIfNeeded()
            let box = FluidAudioDiarizerBox.shared
            box.install(models: models)
            return box.isReady
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    private func prepareSpeakerKit() async -> Bool {
        #if canImport(SpeakerKit)
        do {
            let kit = try await SpeakerKit()
            SpeakerKitDiarizerBox.shared.store(kit)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    private func diarizeWithFluidAudio(_ samples: [Float]) -> [TaktTimedSpeaker] {
        #if canImport(FluidAudio)
        return FluidAudioDiarizerBox.shared.diarize(samples)
        #else
        return []
        #endif
    }

    private func diarizeWithSpeakerKit(_ samples: [Float]) async -> [TaktTimedSpeaker] {
        #if canImport(SpeakerKit)
        return await SpeakerKitDiarizerBox.shared.diarize(samples)
        #else
        return []
        #endif
    }
}

#if canImport(FluidAudio)
/// Holds the streaming diarizer for one meeting so cluster ids stay stable.
private final class FluidAudioDiarizerBox: @unchecked Sendable {
    static let shared = FluidAudioDiarizerBox()
    private let lock = NSLock()
    private var diarizer: DiarizerManager?

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return diarizer?.isAvailable == true
    }

    func install(models: DiarizerModels) {
        // Short min duration keeps interjections such as "wait" from being dropped.
        let config = DiarizerConfig(
            // FluidAudio: lower values emit more speakers. 0.7 is the library default.
            clusteringThreshold: 0.7,
            minSpeechDuration: 0.25,
            minEmbeddingUpdateDuration: 1.0,
            minSilenceGap: 0.35,
            numClusters: -1,
            minActiveFramesCount: 8,
            debugMode: false,
            chunkDuration: 5.0,
            chunkOverlap: 0.5
        )
        let manager = DiarizerManager(config: config)
        manager.initialize(models: models)
        lock.lock()
        diarizer = manager
        lock.unlock()
    }

    func diarize(_ samples: [Float]) -> [TaktTimedSpeaker] {
        lock.lock()
        let manager = diarizer
        lock.unlock()
        guard let manager else { return [] }
        do {
            let result = try manager.performCompleteDiarization(samples)
            return result.segments.compactMap { segment in
                let cluster = segment.speakerId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cluster.isEmpty else { return nil }
                return TaktTimedSpeaker(
                    clusterID: cluster,
                    start: TimeInterval(segment.startTimeSeconds),
                    end: TimeInterval(segment.endTimeSeconds)
                )
            }
        } catch {
            return []
        }
    }
}
#endif

#if canImport(SpeakerKit)
private final class SpeakerKitDiarizerBox: @unchecked Sendable {
    static let shared = SpeakerKitDiarizerBox()
    private let lock = NSLock()
    private var kit: SpeakerKit?

    func store(_ kit: SpeakerKit) {
        lock.lock()
        self.kit = kit
        lock.unlock()
    }

    func diarize(_ samples: [Float]) async -> [TaktTimedSpeaker] {
        lock.lock()
        let kit = self.kit
        lock.unlock()
        guard let kit else { return [] }
        do {
            let result = try await kit.diarize(audioArray: samples)
            return result.segments.compactMap { segment in
                guard let speakerId = segment.speaker.speakerId else { return nil }
                return TaktTimedSpeaker(
                    clusterID: "cluster-\(speakerId)",
                    start: TimeInterval(segment.startTime),
                    end: TimeInterval(segment.endTime)
                )
            }
        } catch {
            return []
        }
    }
}
#endif
