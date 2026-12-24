import AVFoundation
import Foundation

/// Living meeting assistant: listen, keep the transcript and audio, interpret from what
/// was said plus what this user has already learned, then remember the new decisions.
@MainActor
final class TaktMeetingAssistant: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var liveLines: [TaktTranscriptLine] = []
    @Published private(set) var partialText = ""
    @Published private(set) var partialLanguage: String?
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastError: String?
    @Published private(set) var activeMeeting: TaktMeetingRecord?
    @Published private(set) var hardware = TaktMagSafeListener.status()
    @Published private(set) var listenerCheckMessage: String?
    @Published private(set) var speakerSense: TaktSpeakerSense = .pause

    private let store: TaktMeetingStore
    private let transcriber: any TaktSpeechTranscribing
    private let interpreter: any TaktMeetingInterpreting
    private let microphoneGate: TaktMicrophoneGate
    private let diarizer: any TaktMeetingDiarizing
    private let now: () -> Date

    private var listenTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var diarizeTask: Task<Void, Never>?
    private var routeObserver: NSObjectProtocol?
    private var startedAt: Date?
    private var activeSource: TaktListenSource?
    private var liveSegments: [TaktTimedSpeaker] = []

    init(
        store: TaktMeetingStore,
        transcriber: any TaktSpeechTranscribing = TaktSpeechEngines.makeDefault(),
        interpreter: any TaktMeetingInterpreting = TaktRootedMeetingInterpreter(),
        microphoneGate: TaktMicrophoneGate? = nil,
        diarizer: any TaktMeetingDiarizing = TaktOnDeviceMeetingDiarizer(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.transcriber = transcriber
        self.interpreter = interpreter
        self.microphoneGate = microphoneGate ?? TaktMicrophoneGate()
        self.diarizer = diarizer
        self.now = now
    }

    func refreshHardware() {
        hardware = TaktMagSafeListener.status()
    }

    /// Menu action under Meeting Actions. Always reports a real hardware result.
    func checkListener() {
        refreshHardware()
        listenerCheckMessage = TaktMagSafeListener.checkMessage(for: hardware)
        if hardware.connected {
            lastError = nil
        }
    }

    func startListening(title: String, source: TaktListenSource, consentGranted: Bool) {
        guard consentGranted else {
            lastError = "Listening starts only after everyone in the room has been told and you confirm consent."
            return
        }
        guard !isListening else { return }
        guard microphoneGate.acquire(.meeting) else {
            lastError = "The vocal coach is using the microphone. End the talk before listening to a meeting."
            return
        }
        refreshHardware()
        if source == .magSafeListener {
            guard hardware.connected else {
                microphoneGate.release(.meeting)
                lastError = "The MagSafe listener is not connected. Attach it, or listen with the iPhone microphone."
                return
            }
        }

        let started = now()
        startedAt = started
        let meetingID = UUID()
        let audioName = store.makeAudioFileName(for: meetingID)
        let meeting = TaktMeetingRecord(
            id: meetingID,
            title: TaktMeetingTitle.resolved(title, startedAt: started),
            startedAt: started,
            endedAt: nil,
            source: source,
            lines: [],
            interpretation: nil,
            consentGrantedAt: started,
            audioFileName: audioName,
            speakerSense: .pause
        )
        activeMeeting = meeting
        activeSource = source
        liveLines = []
        partialText = ""
        partialLanguage = nil
        elapsed = 0
        lastError = nil
        speakerSense = .pause
        liveSegments = []
        isListening = true
        store.upsert(meeting)
        watchMagSafeRouteIfNeeded(source: source)
        TaktMeetingSampleStore.shared.start()
        startLiveDiarization()

        let recordingURL = store.audioFileURL(named: audioName)
        listenTask = Task { [weak self, transcriber] in
            do {
                for try await chunk in transcriber.transcriptStream(
                    preferMagSafeListener: source == .magSafeListener,
                    recordingURL: recordingURL
                ) {
                    self?.ingest(chunk)
                }
            } catch is CancellationError {
                // Stopped by the user after the engine flushed the session.
            } catch {
                if self?.liveLines.isEmpty == false || self?.partialText.isEmpty == false {
                    self?.lastError = Self.describe(error)
                    _ = await self?.stopAndInterpret()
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
    func stopAndInterpret() async -> TaktMeetingRecord? {
        let finishing = listenTask
        transcriber.requestStop()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingRoute()
        isListening = false
        activeSource = nil
        microphoneGate.release(.meeting)
        let flushWatch = Task {
            try? await Task.sleep(for: .seconds(30))
            finishing?.cancel()
        }
        await finishing?.value
        flushWatch.cancel()
        finishing?.cancel()

        guard var meeting = activeMeeting else {
            TaktMeetingSampleStore.shared.stop()
            return nil
        }
        if !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let line = TaktTranscriptLine(
                spokenAt: now(),
                text: partialText,
                isFinal: true,
                language: partialLanguage
            )
            meeting.lines.append(line)
            liveLines.append(line)
            partialText = ""
            partialLanguage = nil
        }
        meeting.endedAt = now()
        let previousLines = liveLines
        liveLines = await transcriptCoveringWholeRecording(meeting: meeting, liveLines: liveLines)
        meeting.lines = liveLines
        let sensed = await sensedTurns(for: meeting, liveLines: liveLines)
        meeting.lines = TaktMeetingChat.restoreSpeakerLabels(from: previousLines, onto: sensed.lines)
        meeting.speakerSense = sensed.sense
        liveLines = meeting.lines
        speakerSense = sensed.sense
        let interpretation = interpreter.interpret(meeting: meeting, knowledge: store.knowledge)
        meeting.interpretation = interpretation
        store.upsert(meeting)
        store.learn(from: meeting, interpretation: interpretation)
        activeMeeting = meeting
        startedAt = nil
        liveSegments = []
        TaktMeetingSampleStore.shared.stop()
        return meeting
    }

    @discardableResult
    func interpretRecovered(_ meeting: TaktMeetingRecord) async -> TaktMeetingRecord {
        var recovered = meeting
        recovered.endedAt = recovered.endedAt ?? now()
        let previousLines = recovered.lines
        recovered.lines = await transcriptCoveringWholeRecording(meeting: recovered, liveLines: recovered.lines)
        let sensed = await sensedTurns(for: recovered, liveLines: recovered.lines)
        recovered.lines = TaktMeetingChat.restoreSpeakerLabels(from: previousLines, onto: sensed.lines)
        recovered.speakerSense = sensed.sense
        let interpretation = interpreter.interpret(meeting: recovered, knowledge: store.knowledge)
        recovered.interpretation = interpretation
        store.upsert(recovered)
        store.learn(from: recovered, interpretation: interpretation)
        return recovered
    }

    func discardRecovered(_ meeting: TaktMeetingRecord) {
        store.deleteMeeting(id: meeting.id)
    }

    private func startLiveDiarization() {
        diarizeTask = Task { [weak self, diarizer] in
            let ready = await diarizer.prepare()
            guard let self else { return }
            if ready {
                self.speakerSense = .diarization
                self.activeMeeting?.speakerSense = .diarization
            }
            guard ready else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, self.isListening else { return }
                let window = TaktMeetingSampleStore.shared.snapshotSuffix(seconds: 20)
                guard window.samples.count >= Int(TaktAudioResampler.whisperSampleRate * 1.2) else { continue }
                let spans = await diarizer.diarize(samples: window.samples)
                let shifted = spans.map {
                    TaktTimedSpeaker(
                        clusterID: $0.clusterID,
                        start: $0.start + window.startOffset,
                        end: $0.end + window.startOffset
                    )
                }
                self.applyLiveSegments(shifted, windowStart: window.startOffset)
            }
        }
    }

    private func applyLiveSegments(_ spans: [TaktTimedSpeaker], windowStart: TimeInterval) {
        liveSegments.removeAll { $0.end >= windowStart }
        liveSegments.append(contentsOf: spans)
        guard let startedAt else { return }
        liveLines = TaktTranscriptTurns.assign(
            liveLines,
            meetingStartedAt: startedAt,
            segments: liveSegments
        )
        activeMeeting?.lines = liveLines
        if speakerSense == .diarization, let meeting = activeMeeting {
            store.upsert(meeting)
        }
    }

    /// Re-reads the on-device CAF when the live transcript looks shorter than the
    /// recording. A trailing window is never stored as the whole meeting.
    private func transcriptCoveringWholeRecording(
        meeting: TaktMeetingRecord,
        liveLines: [TaktTranscriptLine]
    ) async -> [TaktTranscriptLine] {
        let liveText = liveLines.filter(\.isFinal).map(\.text).joined(separator: " ")
        guard let name = meeting.audioFileName else { return liveLines }
        let url = store.audioFileURL(named: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return liveLines }
        let recordingChunks: [TaktTranscriptChunk]
        do {
            recordingChunks = try await transcriber.transcribeRecordingLines(at: url)
        } catch {
            return liveLines
        }
        let recordingText = recordingChunks.map(\.text).joined(separator: " ")
        let preferred = TaktSessionTranscript.preferred(live: liveText, recording: recordingText)
        guard preferred != liveText.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty else {
            return liveLines
        }
        let ended = meeting.endedAt ?? now()
        let recordingLines: [TaktTranscriptLine]
        if recordingChunks.isEmpty {
            recordingLines = TaktSessionTranscript.lines(
                from: preferred,
                startedAt: meeting.startedAt,
                endedAt: ended
            )
        } else if preferred == recordingText.trimmingCharacters(in: .whitespacesAndNewlines) {
            recordingLines = TaktSessionTranscript.lines(
                from: recordingChunks,
                startedAt: meeting.startedAt,
                endedAt: ended
            )
        } else {
            recordingLines = TaktSessionTranscript.lines(
                from: preferred,
                startedAt: meeting.startedAt,
                endedAt: ended,
                language: recordingChunks.first?.language
            )
        }
        return TaktSessionTranscript.preservingLanguage(
            recordingLines: recordingLines,
            liveLines: liveLines
        )
    }

    private func sensedTurns(
        for meeting: TaktMeetingRecord,
        liveLines: [TaktTranscriptLine]
    ) async -> (lines: [TaktTranscriptLine], sense: TaktSpeakerSense) {
        var samples = TaktMeetingSampleStore.shared.snapshot()
        if samples.isEmpty, let name = meeting.audioFileName {
            samples = TaktMeetingAudioLoader.mono16kSamples(from: store.audioFileURL(named: name))
        }
        var segments = liveSegments
        var sense: TaktSpeakerSense = liveSegments.isEmpty ? .pause : .diarization
        let ready = await diarizer.prepare()
        if ready {
            let full = await diarizer.diarize(samples: samples)
            if !full.isEmpty {
                segments = full
                sense = .diarization
            }
        }
        let lines = TaktTranscriptTurns.assign(
            liveLines,
            meetingStartedAt: meeting.startedAt,
            segments: sense == .diarization ? segments : []
        )
        return (lines, sense)
    }

    private func failListening(_ error: Error) {
        listenTask?.cancel()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingRoute()
        isListening = false
        activeSource = nil
        startedAt = nil
        liveSegments = []
        TaktMeetingSampleStore.shared.stop()
        microphoneGate.release(.meeting)
        if let id = activeMeeting?.id {
            store.deleteMeeting(id: id)
        }
        activeMeeting = nil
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
        Task { await stopAndInterpret() }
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
            var line = TaktTranscriptLine(
                spokenAt: now(),
                text: text,
                isFinal: true,
                language: chunk.language
            )
            var lines = liveLines
            lines.append(line)
            lines = TaktTranscriptTurns.assign(
                lines,
                meetingStartedAt: startedAt,
                segments: liveSegments
            )
            line = lines.last ?? line
            liveLines = lines
            activeMeeting?.lines = lines
            activeMeeting?.speakerSense = speakerSense
            partialText = ""
            partialLanguage = nil
            if let meeting = activeMeeting {
                store.upsert(meeting)
            }
        } else {
            partialText = text
            partialLanguage = chunk.language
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
        case .localModelsUnavailable:
            return "The local transcription model could not be loaded. Meeting audio stayed on this iPhone."
        case .noOnDeviceEngineAvailable:
            return "No on-device transcription engine is available, so listening stayed off rather than upload the meeting."
        case nil:
            if let listen = error as? TaktListenError, listen == .magSafeListenerUnavailable {
                return "The MagSafe listener is not connected."
            }
            return TaktUserFacingSpeechCopy.sanitized(
                "Listening stopped: \(error.localizedDescription)",
                fallback: "Listening stopped. Meeting audio stayed on this iPhone."
            )
        }
    }
}
