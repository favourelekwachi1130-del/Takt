import AVFoundation
import Foundation

/// Honest progress while Stop and Interpret finishes the recording.
enum TaktMeetingStopPhase: Equatable, Sendable {
    case idle
    case finishingTranscript
    case sensingSpeakers
    case interpreting

    var progressCopy: String? {
        switch self {
        case .idle:
            return nil
        case .finishingTranscript:
            return "Finishing the transcript…"
        case .sensingSpeakers:
            return "Finishing the transcript…"
        case .interpreting:
            return "Interpreting what was said…"
        }
    }
}

/// Living meeting assistant: listen, keep the transcript and audio, interpret from what
/// was said plus what this user has already learned, then remember the new decisions.
@MainActor
final class TaktMeetingAssistant: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var isFinishing = false
    @Published private(set) var stopPhase: TaktMeetingStopPhase = .idle
    @Published private(set) var liveLines: [TaktTranscriptLine] = []
    @Published private(set) var partialText = ""
    @Published private(set) var partialLanguage: String?
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastError: String?
    @Published private(set) var lastStopWarning: String?
    @Published private(set) var activeMeeting: TaktMeetingRecord?
    @Published private(set) var lastFinishedMeeting: TaktMeetingRecord?
    @Published private(set) var hardware = TaktMagSafeListener.status()
    @Published private(set) var listenerCheckMessage: String?
    @Published private(set) var speakerSense: TaktSpeakerSense = .pause
    @Published private(set) var interpreterCapability: TaktMeetingInterpreterCapability = .localChildModelNotInstalled

    private let store: TaktMeetingStore
    private let transcriber: any TaktSpeechTranscribing
    private let interpreter: any TaktMeetingInterpreting
    private let interpreterSlot: TaktMeetingInterpreterSlot?
    private let microphoneGate: TaktMicrophoneGate
    private let diarizer: any TaktMeetingDiarizing
    private let now: () -> Date

    private var listenTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var diarizeTask: Task<Void, Never>?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var startedAt: Date?
    private var activeSource: TaktListenSource?
    private var liveSegments: [TaktTimedSpeaker] = []
    private var haltInFlight = false

    init(
        store: TaktMeetingStore,
        transcriber: any TaktSpeechTranscribing = TaktSpeechEngines.makeDefault(),
        interpreter: (any TaktMeetingInterpreting)? = nil,
        interpreterSlot: TaktMeetingInterpreterSlot? = nil,
        microphoneGate: TaktMicrophoneGate? = nil,
        diarizer: any TaktMeetingDiarizing = TaktOnDeviceMeetingDiarizer(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.transcriber = transcriber
        if let interpreter {
            self.interpreter = interpreter
            self.interpreterSlot = interpreterSlot
        } else {
            let slot = interpreterSlot ?? TaktMeetingInterpreterSlot()
            self.interpreterSlot = slot
            self.interpreter = slot.rooted
        }
        self.microphoneGate = microphoneGate ?? TaktMicrophoneGate()
        self.diarizer = diarizer
        self.now = now
        self.interpreterCapability = self.interpreterSlot?.capability ?? .rootedFallback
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
        guard !isListening, !isFinishing else { return }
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
        lastStopWarning = nil
        lastFinishedMeeting = nil
        speakerSense = .pause
        liveSegments = []
        isListening = true
        store.upsert(meeting)
        watchAudioSession(source: source)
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
                self.persistLiveCapture()
                TaktWidgetSyncService.syncMeeting(
                    title: self.activeMeeting?.title ?? "Meeting",
                    elapsed: self.elapsed,
                    listening: self.isListening,
                    startedAt: startedAt
                )
            }
        }
    }

    /// Writes the transcript so far, including a live partial, so a kill can recover it.
    func persistLiveCapture() {
        guard isListening, var meeting = activeMeeting else { return }
        var lines = liveLines
        let partial = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            lines.append(
                TaktTranscriptLine(
                    spokenAt: now(),
                    text: partial,
                    isFinal: false,
                    language: partialLanguage
                )
            )
        }
        meeting.lines = lines
        meeting.speakerSense = speakerSense
        activeMeeting = meeting
        store.upsert(meeting)
    }

    /// Stops capture and leaves the meeting unfinished. Never pretends listening continued.
    func haltListening(reason: TaktListenHaltReason) async {
        guard isListening, !isFinishing, !haltInFlight else { return }
        haltInFlight = true
        persistLiveCapture()
        lastError = reason.userMessage
        let finishing = listenTask
        transcriber.requestStop()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingAudioSession()
        isListening = false
        activeSource = nil
        microphoneGate.release(.meeting)
        let flushWatch = Task {
            try? await Task.sleep(for: .seconds(8))
            finishing?.cancel()
        }
        await finishing?.value
        flushWatch.cancel()
        finishing?.cancel()
        persistLiveCaptureAfterHalt()
        TaktMeetingSampleStore.shared.stop()
        TaktWidgetSyncService.endMeetingVisuals()
        haltInFlight = false
    }

    private func persistLiveCaptureAfterHalt() {
        guard var meeting = activeMeeting else { return }
        var lines = liveLines
        let partial = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            let line = TaktTranscriptLine(
                spokenAt: now(),
                text: partial,
                isFinal: true,
                language: partialLanguage
            )
            lines.append(line)
            liveLines = lines
            partialText = ""
            partialLanguage = nil
        }
        meeting.lines = lines
        meeting.endedAt = nil
        activeMeeting = meeting
        store.upsert(meeting)
    }

    /// Stops capture, interprets the recording, and stores what was learned.
    @discardableResult
    func stopAndInterpret() async -> TaktMeetingRecord? {
        if isFinishing { return lastFinishedMeeting }
        guard isListening else { return lastFinishedMeeting }

        isFinishing = true
        stopPhase = .finishingTranscript
        lastStopWarning = nil

        let finishing = listenTask
        transcriber.requestStop()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingAudioSession()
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
            finishStopProgress()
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
        meeting.lines = liveLines
        store.upsert(meeting)

        let recovered = await recoverTranscriptAndTurns(meeting: meeting, liveLines: liveLines)
        meeting = recovered.meeting
        liveLines = meeting.lines
        speakerSense = meeting.speakerSense ?? .pause
        store.upsert(meeting)

        stopPhase = .interpreting
        let interpreted = await interpretAndLearn(meeting)
        meeting = interpreted
        activeMeeting = meeting
        lastFinishedMeeting = meeting
        startedAt = nil
        liveSegments = []
        TaktMeetingSampleStore.shared.stop()
        finishStopProgress()
        return meeting
    }

    @discardableResult
    func interpretRecovered(_ meeting: TaktMeetingRecord) async -> TaktMeetingRecord {
        if isFinishing {
            return lastFinishedMeeting ?? store.meetings.first(where: { $0.id == meeting.id }) ?? meeting
        }
        isFinishing = true
        stopPhase = .finishingTranscript
        lastStopWarning = nil
        var recovered = meeting
        recovered.endedAt = recovered.endedAt ?? now()
        recovered.lines = recovered.lines.map { line in
            var finalized = line
            finalized.isFinal = true
            return finalized
        }
        activeMeeting = recovered
        liveLines = recovered.lines
        elapsed = max(0, (recovered.endedAt ?? now()).timeIntervalSince(recovered.startedAt))
        speakerSense = recovered.speakerSense ?? .pause
        store.upsert(recovered)
        let restored = await recoverTranscriptAndTurns(meeting: recovered, liveLines: recovered.lines)
        recovered = restored.meeting
        store.upsert(recovered)
        stopPhase = .interpreting
        recovered = await interpretAndLearn(recovered)
        lastFinishedMeeting = recovered
        finishStopProgress()
        return recovered
    }

    /// Re-runs interpretation from the stored verbatim transcript. Does not invent notes.
    @discardableResult
    func retryInterpretation(_ meeting: TaktMeetingRecord) async -> TaktMeetingRecord {
        if isFinishing {
            return lastFinishedMeeting ?? store.meetings.first(where: { $0.id == meeting.id }) ?? meeting
        }
        isFinishing = true
        stopPhase = .finishingTranscript
        lastError = nil
        lastStopWarning = nil
        var current = store.meetings.first(where: { $0.id == meeting.id }) ?? meeting
        current.endedAt = current.endedAt ?? now()
        if current.audioFileName != nil {
            let restored = await recoverTranscriptAndTurns(meeting: current, liveLines: current.lines)
            current = restored.meeting
            store.upsert(current)
        }
        stopPhase = .interpreting
        current = await interpretAndLearn(current)
        lastFinishedMeeting = current
        finishStopProgress()
        return current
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

    private func recoverTranscriptAndTurns(
        meeting: TaktMeetingRecord,
        liveLines: [TaktTranscriptLine]
    ) async -> (meeting: TaktMeetingRecord, warning: String?) {
        var recovered = meeting
        let previousLines = liveLines
        stopPhase = .finishingTranscript
        let covered = await transcriptCoveringWholeRecording(meeting: recovered, liveLines: liveLines)
        recovered.lines = covered
        if covered.isEmpty, recovered.audioFileName != nil {
            lastStopWarning = "The recording was saved, but the transcript could not be finished. Interpret again to retry."
        } else if covered.map(\.text) == liveLines.map(\.text),
                  let name = recovered.audioFileName,
                  FileManager.default.fileExists(atPath: store.audioFileURL(named: name).path),
                  liveLines.isEmpty {
            lastStopWarning = "The recording was saved, but no speech was recovered yet. Interpret again to retry."
        }
        stopPhase = .sensingSpeakers
        let sensed = await sensedTurns(for: recovered, liveLines: recovered.lines)
        recovered.lines = TaktMeetingChat.restoreSpeakerLabels(from: previousLines, onto: sensed.lines)
        recovered.speakerSense = sensed.sense
        return (recovered, lastStopWarning)
    }

    private func interpretAndLearn(_ meeting: TaktMeetingRecord) async -> TaktMeetingRecord {
        var interpreted = meeting
        let result = await runInterpretation(meeting: interpreted)
        interpreted.interpretation = result.interpretation
        if interpreted.lines.filter(\.isFinal).isEmpty {
            lastStopWarning = lastStopWarning ?? "Nothing was captured, so there is nothing to interpret."
        } else if result.interpretation.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lastStopWarning = "Interpretation is incomplete. Interpret again from the stored transcript."
            interpreted.interpretation = interpreter.interpret(meeting: interpreted, knowledge: store.knowledge)
        }
        store.upsert(interpreted)
        if let interpretation = interpreted.interpretation {
            store.learn(
                from: interpreted,
                interpretation: interpretation,
                proposed: result.proposedKnowledge
            )
        }
        return interpreted
    }

    private func runInterpretation(
        meeting: TaktMeetingRecord
    ) async -> (interpretation: TaktMeetingInterpretation, proposedKnowledge: [TaktKnowledgeCard]) {
        if let interpreterSlot {
            interpreterCapability = interpreterSlot.capability
            return await interpreterSlot.interpret(meeting: meeting, knowledge: store.knowledge)
        }
        return (interpreter.interpret(meeting: meeting, knowledge: store.knowledge), [])
    }

    private func finishStopProgress() {
        isFinishing = false
        stopPhase = .idle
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
            lastStopWarning = "The recording was saved, but the full transcript could not be re-read. Interpret again to retry."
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
        var segments = liveSegments
        var sense: TaktSpeakerSense = liveSegments.isEmpty ? .pause : .diarization
        let ready = await diarizer.prepare()
        if ready {
            let fromFile = await diarizeRecordingWindows(meeting: meeting)
            if !fromFile.isEmpty {
                segments = fromFile
                sense = .diarization
            } else {
                let liveWindow = TaktMeetingSampleStore.shared.snapshot()
                if !liveWindow.isEmpty {
                    let full = await diarizer.diarize(samples: liveWindow)
                    if !full.isEmpty {
                        let offset = max(0, TaktMeetingSampleStore.shared.capturedDuration - Double(liveWindow.count) / TaktAudioResampler.whisperSampleRate)
                        segments = full.map {
                            TaktTimedSpeaker(
                                clusterID: $0.clusterID,
                                start: $0.start + offset,
                                end: $0.end + offset
                            )
                        }
                        sense = .diarization
                    }
                }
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
        persistLiveCapture()
        listenTask?.cancel()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingAudioSession()
        isListening = false
        activeSource = nil
        TaktMeetingSampleStore.shared.stop()
        microphoneGate.release(.meeting)
        TaktWidgetSyncService.endMeetingVisuals()
        let capturedSomething = liveLines.isEmpty == false
            || partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || meetingAudioExists()
        if capturedSomething {
            persistLiveCaptureAfterHalt()
            lastError = Self.describe(error)
            return
        }
        startedAt = nil
        liveSegments = []
        if let id = activeMeeting?.id {
            store.deleteMeeting(id: id)
        }
        activeMeeting = nil
        lastError = Self.describe(error)
    }

    private func meetingAudioExists() -> Bool {
        guard let name = activeMeeting?.audioFileName else { return false }
        return FileManager.default.fileExists(atPath: store.audioFileURL(named: name).path)
    }

    private func diarizeRecordingWindows(meeting: TaktMeetingRecord) async -> [TaktTimedSpeaker] {
        guard let name = meeting.audioFileName else { return [] }
        let url = store.audioFileURL(named: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let total = TaktMeetingAudioLoader.duration(of: url)
        guard total > 0 else { return [] }
        var spans: [TaktTimedSpeaker] = []
        var start: TimeInterval = 0
        let window = TaktMeetingAudioLoader.diarizationWindowSeconds
        let hop = max(0.5, window - TaktMeetingAudioLoader.diarizationOverlapSeconds)
        while start < total {
            let samples = TaktMeetingAudioLoader.mono16kSamples(from: url, start: start, duration: window)
            if samples.isEmpty { break }
            let local = await diarizer.diarize(samples: samples)
            spans.append(contentsOf: local.map {
                TaktTimedSpeaker(
                    clusterID: $0.clusterID,
                    start: $0.start + start,
                    end: $0.end + start
                )
            })
            if start + window >= total { break }
            start += hop
        }
        return spans
    }

    private func watchAudioSession(source: TaktListenSource) {
        stopWatchingAudioSession()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRouteChange()
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleInterruption(note)
            }
        }
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isListening else { return }
                await self.haltListening(reason: .mediaServicesReset)
            }
        }
        _ = source
    }

    private func handleRouteChange() {
        refreshHardware()
        guard isListening, let source = activeSource else { return }
        let hasInput = !(AVAudioSession.sharedInstance().currentRoute.inputs.isEmpty)
        guard let reason = TaktListenInterruptionPolicy.routeChangeHalt(
            source: source,
            magSafeConnected: hardware.connected,
            hasAudioInput: hasInput
        ) else { return }
        Task { await haltListening(reason: reason) }
    }

    private func handleInterruption(_ note: Notification) {
        guard isListening, let source = activeSource else { return }
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
        let kind: TaktListenInterruptionPolicy.Kind = type == .ended ? .ended : .began
        refreshHardware()
        let hasInput = !(AVAudioSession.sharedInstance().currentRoute.inputs.isEmpty)
        guard let reason = TaktListenInterruptionPolicy.haltReason(
            kind: kind,
            source: source,
            magSafeConnected: hardware.connected,
            hasAudioInput: hasInput
        ) else { return }
        Task { await haltListening(reason: reason) }
    }

    private func stopWatchingAudioSession() {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        if let mediaResetObserver {
            NotificationCenter.default.removeObserver(mediaResetObserver)
            self.mediaResetObserver = nil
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
