import AudioToolbox
import AVFoundation
import Foundation

/// Writes the same mic tap used for recognition to an on-device CAF file.
/// Resume opens an existing file at the end so earlier audio is kept.
final class TaktMeetingAudioWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var extFile: ExtAudioFileRef?
    private let url: URL
    private let sidecarURL: URL?

    init(url: URL, format: AVAudioFormat) throws {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path),
           TaktMeetingAudioLoader.duration(of: url) > 0 {
            if Self.openForAppend(url: url, format: format, into: &extFile) {
                sidecarURL = nil
                TaktMeetingFileProtection.protectRecordingAudio(at: url)
            } else {
                let sidecar = url.deletingPathExtension().appendingPathExtension("resume.caf")
                sidecarURL = sidecar
                file = try AVAudioFile(forWriting: sidecar, settings: format.settings)
                TaktMeetingFileProtection.protectRecordingAudio(at: url)
                TaktMeetingFileProtection.protectRecordingAudio(at: sidecar)
            }
        } else {
            sidecarURL = nil
            file = try AVAudioFile(forWriting: url, settings: format.settings)
            TaktMeetingFileProtection.protectRecordingAudio(at: url)
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if let file {
            try? file.write(from: buffer)
            return
        }
        if let extFile {
            ExtAudioFileWrite(extFile, buffer.frameLength, buffer.audioBufferList)
        }
    }

    func close() {
        lock.lock()
        file = nil
        if let extFile {
            ExtAudioFileDispose(extFile)
            self.extFile = nil
        }
        let sidecar = sidecarURL
        lock.unlock()
        if let sidecar {
            do {
                try TaktMeetingAudioLoader.appendRecording(from: sidecar, onto: url)
                try FileManager.default.removeItem(at: sidecar)
            } catch {
                // Keep the sidecar so Stop can merge it later.
            }
        }
    }

    private static func openForAppend(
        url: URL,
        format: AVAudioFormat,
        into extFile: inout ExtAudioFileRef?
    ) -> Bool {
        var ref: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &ref) == noErr, let ref else { return false }
        var client = format.streamDescription.pointee
        let setStatus = ExtAudioFileSetProperty(
            ref,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client
        )
        guard setStatus == noErr else {
            ExtAudioFileDispose(ref)
            return false
        }
        var frames: Int64 = 0
        var size = UInt32(MemoryLayout<Int64>.size)
        guard ExtAudioFileGetProperty(
            ref,
            kExtAudioFileProperty_FileLengthFrames,
            &size,
            &frames
        ) == noErr else {
            ExtAudioFileDispose(ref)
            return false
        }
        guard ExtAudioFileSeek(ref, frames) == noErr else {
            ExtAudioFileDispose(ref)
            return false
        }
        extFile = ref
        return true
    }
}

@MainActor
final class TaktMeetingAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    private var player: AVAudioPlayer?

    func play(url: URL) {
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            player.play()
            self.player = player
            isPlaying = true
        } catch {
            isPlaying = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
        }
    }
}
