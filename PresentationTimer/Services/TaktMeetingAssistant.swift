import AVFoundation
import Foundation

/// Living meeting assistant: listen, keep the transcript, interpret from what was said
/// plus what this user has already learned, then remember the new decisions.
@MainActor
final class TaktMeetingAssistant: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var liveLines: [TaktTranscriptLine] = []
    @Published private(set) var partialText = ""
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastError: String?
    @Published private(set) var activeMeeting: TaktMeetingRecord?
    @Published private(set) var hardware = TaktMagSafeListener.status()

    private let store: TaktMeetingStore
    private let transcriber: any TaktSpeechTranscribing
    private let interpreter: any TaktMeetingInterpreting
    private let now: () -> Date

    private var listenTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var routeObserver: NSObjectProtocol?
    private var startedAt: Date?
    private var activeSource: TaktListenSource?

    init(
        store: TaktMeetingStore,
        transcriber: any TaktSpeechTranscribing = TaktSpeechTranscriber(),
        interpreter: any TaktMeetingInterpreting = TaktRootedMeetingInterpreter(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.transcriber = transcriber
        self.interpreter = interpreter
        self.now = now
    }

    func refreshHardware() {
        hardware = TaktMagSafeListener.status()
    }

    func startListening(title: String, source: TaktListenSource, consentGranted: Bool) {
        guard consentGranted else {
            lastError = "Listening starts only after everyone in the room has been told and you confirm consent."
            return
        }
        guard !isListening else { return }
        refreshHardware()
        if source == .magSafeListener {
            guard hardware.connected else {
                lastError = "The MagSafe listener is not connected. Attach it, or listen with the iPhone microphone."
                return
            }
        }

        let started = now()
        startedAt = started
        let meeting = TaktMeetingRecord(
            id: UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Meeting" : title,
            startedAt: started,
            endedAt: nil,
            source: source,
            lines: [],
            interpretation: nil
        )
        activeMeeting = meeting
        activeSource = source
        liveLines = []
        partialText = ""
        elapsed = 0
        lastError = nil
        isListening = true
        watchMagSafeRouteIfNeeded(source: source)

        listenTask = Task { [weak self, transcriber] in
            do {
                for try await chunk in transcriber.transcriptStream(preferMagSafeListener: source == .magSafeListener) {
                    if Task.isCancelled { break }
                    self?.ingest(chunk)
                }
            } catch is CancellationError {
                // Stopped by the user.
            } catch {
                if self?.liveLines.isEmpty == false || self?.partialText.isEmpty == false {
                    self?.lastError = Self.describe(error)
                    _ = self?.stopAndInterpret()
                } else {
                    self?.failListening(error)
                }
            }
        }

        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = max(0, self.now().timeIntervalSince(startedAt))
            }
        }
    }

    /// Stops capture, interprets the recording, and stores what was learned.
    @discardableResult
    func stopAndInterpret() -> TaktMeetingRecord? {
        listenTask?.cancel()
        clockTask?.cancel()
        listenTask = nil
        clockTask = nil
        stopWatchingRoute()
        isListening = false
        activeSource = nil

        guard var meeting = activeMeeting else { return nil }
        if !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let line = TaktTranscriptLine(spokenAt: now(), text: partialText, isFinal: true)
            meeting.lines.append(line)
            liveLines.append(line)
            partialText = ""
        }
        meeting.endedAt = now()
        meeting.lines = liveLines
        let interpretation = interpreter.interpret(meeting: meeting, knowledge: store.knowledge)
        meeting.interpretation = interpretation
        store.upsert(meeting)
        store.learn(from: meeting, interpretation: interpretation)
        activeMeeting = meeting
        startedAt = nil
        return meeting
    }

    private func failListening(_ error: Error) {
        listenTask?.cancel()
        clockTask?.cancel()
        listenTask = nil
        clockTask = nil
        stopWatchingRoute()
        isListening = false
        activeSource = nil
        startedAt = nil
        lastError = Self.describe(error)
    }

    private func watchMagSafeRouteIfNeeded(source: TaktListenSource) {
        stopWatchingRoute()
        guard source == .magSafeListener else { return }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRouteChange()
            }
        }
    }

    private func handleRouteChange() {
        refreshHardware()
        guard isListening, activeSource == .magSafeListener, !hardware.connected else { return }
        lastError = "The MagSafe listener disconnected. Listening stopped so the phone mic is not treated as the hardware."
        _ = stopAndInterpret()
    }

    private func stopWatchingRoute() {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
    }

    private func ingest(_ chunk: TaktTranscriptChunk) {
        let text = chunk.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if chunk.isFinal {
            let line = TaktTranscriptLine(spokenAt: now(), text: text, isFinal: true)
            liveLines.append(line)
            activeMeeting?.lines.append(line)
            partialText = ""
        } else {
            partialText = text
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error as? TaktTranscriberError {
        case .microphoneDenied:
            return "Microphone access was denied. Enable it in Settings to listen."
        case .speechRecognitionDenied:
            return "Speech recognition was denied. Enable it in Settings to listen."
        case .recognizerUnavailable:
            return "Speech recognition is unavailable right now."
        case .onDeviceRecognitionUnsupported:
            return "This device cannot transcribe on-device, so listening stayed off rather than upload the meeting."
        case nil:
            if let listen = error as? TaktListenError, listen == .magSafeListenerUnavailable {
                return "The MagSafe listener is not connected."
            }
            return "Listening stopped: \(error.localizedDescription)"
        }
    }
}
