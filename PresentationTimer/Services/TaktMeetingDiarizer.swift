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
    /// Full-recording pass used at Stop. Defaults to the live diarizer.
    func diarizeRecording(samples: [Float]) async -> [TaktTimedSpeaker]
}

extension TaktMeetingDiarizing {
    func diarizeRecording(samples: [Float]) async -> [TaktTimedSpeaker] {
        await diarize(samples: samples)
    }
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
            Task { await self.prepareOfflineFluidAudio() }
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

    func diarizeRecording(samples: [Float]) async -> [TaktTimedSpeaker] {
        guard samples.count >= Int(TaktAudioResampler.whisperSampleRate * 0.4) else { return [] }
        if currentBackend() == .fluidAudio {
            await prepareOfflineFluidAudio()
            let offline = await diarizeOfflineWithFluidAudio(samples)
            if !offline.isEmpty { return offline }
        }
        return await diarize(samples: samples)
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

    private func prepareOfflineFluidAudio() async {
        #if canImport(FluidAudio)
        await FluidAudioDiarizerBox.shared.prepareOffline()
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

    private func diarizeOfflineWithFluidAudio(_ samples: [Float]) async -> [TaktTimedSpeaker] {
        #if canImport(FluidAudio)
        return await FluidAudioDiarizerBox.shared.diarizeOffline(samples)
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
/// Holds diarizer models. Each complete pass gets a fresh manager so a long
/// meeting cannot accumulate leftover clusters from earlier windows.
private final class FluidAudioDiarizerBox: @unchecked Sendable {
    static let shared = FluidAudioDiarizerBox()
    private let lock = NSLock()
    private var models: DiarizerModels?
    private var offline: OfflineDiarizerManager?

    /// Lower clustering thresholds invent extra speakers. 0.84 keeps a
    /// two-person conversation together without requiring known voices.
    private let config = DiarizerConfig(
        clusteringThreshold: 0.84,
        minSpeechDuration: 0.25,
        minEmbeddingUpdateDuration: 1.0,
        minSilenceGap: 0.45,
        numClusters: -1,
        minActiveFramesCount: 10,
        debugMode: false,
        chunkDuration: 10.0,
        chunkOverlap: 1.0
    )

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return models != nil
    }

    func install(models: DiarizerModels) {
        lock.lock()
        self.models = models
        lock.unlock()
    }

    func prepareOffline() async {
        lock.lock()
        let alreadyReady = offline != nil
        lock.unlock()
        guard !alreadyReady else { return }
        do {
            let manager = OfflineDiarizerManager()
            try await manager.prepareModels()
            lock.lock()
            offline = manager
            lock.unlock()
        } catch {
            lock.lock()
            if offline == nil {
                offline = nil
            }
            lock.unlock()
        }
    }

    func diarize(_ samples: [Float]) -> [TaktTimedSpeaker] {
        lock.lock()
        let models = self.models
        let config = self.config
        lock.unlock()
        guard let models else { return [] }
        let manager = DiarizerManager(config: config)
        manager.initialize(models: models)
        guard manager.isAvailable else { return [] }
        do {
            let result = try manager.performCompleteDiarization(samples)
            return Self.spans(from: result.segments.map {
                ($0.speakerId, TimeInterval($0.startTimeSeconds), TimeInterval($0.endTimeSeconds))
            })
        } catch {
            return []
        }
    }

    func diarizeOffline(_ samples: [Float]) async -> [TaktTimedSpeaker] {
        lock.lock()
        let manager = offline
        lock.unlock()
        guard let manager else { return [] }
        do {
            let result = try await manager.process(audio: samples)
            return Self.spans(from: result.segments.map {
                ($0.speakerId, TimeInterval($0.startTimeSeconds), TimeInterval($0.endTimeSeconds))
            })
        } catch {
            return []
        }
    }

    private static func spans(
        from segments: [(String, TimeInterval, TimeInterval)]
    ) -> [TaktTimedSpeaker] {
        segments.compactMap { cluster, start, end in
            let id = cluster.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return nil }
            return TaktTimedSpeaker(clusterID: id, start: start, end: end)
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
