import AVFoundation
import Foundation

/// Honest progress while Stop and Interpret finishes the recording.
enum TaktMeetingStopPhase: Equatable, Sendable {
    case idle
    case finishingTranscript
    case sensingSpeakers
    case interpreting

    var progressCopy: String? {
        progressCopy(fraction: nil)
    }

    func progressCopy(fraction: Double?) -> String? {
        switch self {
        case .idle:
            return nil
        case .finishingTranscript, .sensingSpeakers:
            if let fraction {
                let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
                return "Finishing the transcript… \(percent)%"
            }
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
    @Published private(set) var isPausedForInterruption = false
    @Published private(set) var isFinishing = false
    @Published private(set) var stopPhase: TaktMeetingStopPhase = .idle
    @Published private(set) var stopProgressFraction: Double?
    @Published private(set) var liveLines: [TaktTranscriptLine] = []
    @Published private(set) var partialText = ""
    @Published private(set) var partialLanguage: String?
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastError: String?
    @Published private(set) var listenStatus: String?
    @Published private(set) var lastStopWarning: String?
    @Published private(set) var activeMeeting: TaktMeetingRecord?
    @Published private(set) var lastFinishedMeeting: TaktMeetingRecord?
    @Published private(set) var hardware = TaktMagSafeListener.status()
    @Published private(set) var listenerCheckMessage: String?
    @Published private(set) var speakerSense: TaktSpeakerSense = .pause
    @Published private(set) var soundNotice: String?
    @Published private(set) var capturedSounds: [TaktCapturedSound] = []
    @Published private(set) var voiceActive = false
    @Published private(set) var interpreterCapability: TaktMeetingInterpreterCapability = .localChildModelNotInstalled
    @Published private(set) var resumeDecision: TaktListenResumeDecision = .none

    private let store: TaktMeetingStore
    private let transcriber: any TaktSpeechTranscribing
    private let interpreter: any TaktMeetingInterpreting
    private let interpreterSlot: TaktMeetingInterpreterSlot?
    private let microphoneGate: TaktMicrophoneGate
    private let diarizer: any TaktMeetingDiarizing
    private let liveListenStore: TaktLiveListenStore
    private let microphoneGranted: () -> Bool
    private let magSafeStatus: () -> TaktMagSafeListenerStatus
    private let magSafeCurrentInput: () -> Bool
    private let magSafePreferInput: () -> Void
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
    private var liveVoicePrints: [String: TaktVoicePrint] = [:]
    private var haltInFlight = false
    private var sceneIsActive = true
    private var lastScenePhase: TaktPersistedScenePhase = .active
    private var interruptionResumeTask: Task<Void, Never>?

    init(
        store: TaktMeetingStore,
        transcriber: any TaktSpeechTranscribing = TaktSpeechEngines.makeDefault(),
        interpreter: (any TaktMeetingInterpreting)? = nil,
        interpreterSlot: TaktMeetingInterpreterSlot? = nil,
        microphoneGate: TaktMicrophoneGate? = nil,
        diarizer: any TaktMeetingDiarizing = TaktOnDeviceMeetingDiarizer(),
        liveListenStore: TaktLiveListenStore? = nil,
        microphoneGranted: @escaping () -> Bool = {
            AVAudioApplication.shared.recordPermission == .granted
        },
        magSafeStatus: @escaping () -> TaktMagSafeListenerStatus = {
            TaktMagSafeListener.status()
        },
        magSafeCurrentInput: @escaping () -> Bool = {
            TaktMagSafeListener.listenerIsCurrentInput()
        },
        magSafePreferInput: @escaping () -> Void = {
            try? TaktMagSafeListener.preferListenerInput()
        },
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
        self.liveListenStore = liveListenStore ?? TaktLiveListenStore(directory: store.directory)
        self.microphoneGranted = microphoneGranted
        self.magSafeStatus = magSafeStatus
        self.magSafeCurrentInput = magSafeCurrentInput
        self.magSafePreferInput = magSafePreferInput
        self.now = now
        self.interpreterCapability = self.interpreterSlot?.capability ?? .rootedFallback
    }

    var isCapturingMeeting: Bool {
        isListening || isPausedForInterruption
    }

    func setScenePhase(_ phase: TaktPersistedScenePhase) {
        lastScenePhase = phase
        sceneIsActive = phase == .active
        persistListenSnapshot()
        if phase == .active, isPausedForInterruption {
            interruptionResumeTask?.cancel()
            interruptionResumeTask = Task { [weak self] in
                await self?.resumeAfterInterruptionIfPossible()
            }
        }
    }

    func refreshHardware() {
        hardware = magSafeStatus()
    }

    /// MagSafe capture is valid only when the accessory is the current input.
    /// A listed-but-not-current port is not treated as the active microphone.
    private func magSafeIsActiveInput(for source: TaktListenSource) -> Bool {
        source != .magSafeListener || magSafeCurrentInput()
    }

    /// If the listener is still attached but iOS moved the route, ask for it
    /// again. Capture continues only when that accessory is actually current.
    private func restoreMagSafeInputIfNeeded(for source: TaktListenSource) {
        guard source == .magSafeListener else { return }
        refreshHardware()
        guard hardware.connected, !magSafeCurrentInput() else { return }
        magSafePreferInput()
        refreshHardware()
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
        guard !isListening, !isPausedForInterruption, !isFinishing else { return }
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
            speakerSense: .pause,
            lastLiveCaptureAt: started,
            listeningWasActive: true
        )
        beginCapture(meeting: meeting, source: source, resetTranscript: true)
    }

    /// Restores an unfinished meeting and continues capture on the same recording.
    func resumeListening(_ meeting: TaktMeetingRecord) {
        guard !isListening, !isFinishing else { return }
        guard meeting.endedAt == nil else { return }
        guard meeting.consentGrantedAt != nil else {
            lastError = TaktListenResumePolicy.blockedMessage(for: .blockedConsent)
            resumeDecision = .blockedConsent
            return
        }
        refreshHardware()
        if meeting.source == .magSafeListener, !hardware.connected {
            lastError = TaktListenResumePolicy.blockedMessage(for: .blockedMagSafe)
            resumeDecision = .blockedMagSafe
            restoreUnfinishedMeeting(meeting)
            return
        }
        guard microphoneGate.acquire(.meeting) else {
            lastError = "The vocal coach is using the microphone. End the talk before listening to a meeting."
            return
        }
        if let name = meeting.audioFileName {
            TaktMeetingAudioLoader.mergeResumeSidecarIfNeeded(onto: store.audioFileURL(named: name))
        }
        var restored = meeting
        restored.listeningWasActive = true
        restoreUnfinishedMeeting(restored)
        beginCapture(meeting: restored, source: restored.source, resetTranscript: false)
        listenStatus = "Listening again."
        lastError = nil
        resumeDecision = .none
    }

    /// Called on launch. Restores the unfinished meeting and auto-resumes when policy allows.
    func restoreAfterLaunch() async {
        guard !isListening, !isFinishing else { return }
        refreshHardware()
        let snapshot = liveListenStore.load()
        let unfinished = store.unfinishedMeetings.first { meeting in
            snapshot?.meetingID == meeting.id
        } ?? store.unfinishedMeetings.first
        guard let meeting = unfinished else {
            resumeDecision = .none
            return
        }
        restoreUnfinishedMeeting(meeting)
        let decision = TaktListenResumePolicy.decision(
            TaktListenResumePolicy.Inputs(
                listeningWasActive: snapshot?.listeningActive ?? meeting.listeningWasActive ?? false,
                unfinishedMeeting: true,
                consentRecorded: meeting.consentGrantedAt != nil,
                microphoneGranted: microphoneGranted(),
                source: meeting.source,
                magSafeConnected: hardware.connected,
                // Launch has no live record session yet, so current-route is
                // not meaningful. Capture still fail-closes unless MagSafe
                // becomes the current input after the session starts.
                magSafeIsCurrentInput: meeting.source != .magSafeListener || hardware.connected,
                lastScenePhase: snapshot?.lastScenePhase ?? .background,
                lastHeartbeatAt: snapshot?.lastHeartbeatAt ?? meeting.lastLiveCaptureAt,
                now: now(),
                userStopped: snapshot?.userStopped ?? false
            )
        )
        resumeDecision = decision
        if let blocked = TaktListenResumePolicy.blockedMessage(for: decision) {
            lastError = blocked
            listenStatus = blocked
            return
        }
        if decision == .autoResume {
            resumeListening(meeting)
        }
    }

    private func restoreUnfinishedMeeting(_ meeting: TaktMeetingRecord) {
        activeMeeting = meeting
        activeSource = meeting.source
        liveLines = meeting.lines.filter(\.isFinal)
        partialText = meeting.lines.last(where: { !$0.isFinal })?.text ?? ""
        partialLanguage = meeting.lines.last(where: { !$0.isFinal })?.language
        startedAt = meeting.startedAt
        elapsed = max(0, now().timeIntervalSince(meeting.startedAt))
        speakerSense = meeting.speakerSense ?? .pause
        capturedSounds = meeting.soundEvents ?? []
        lastFinishedMeeting = nil
    }

    private func beginCapture(meeting: TaktMeetingRecord, source: TaktListenSource, resetTranscript: Bool) {
        startedAt = meeting.startedAt
        activeMeeting = meeting
        activeSource = source
        if resetTranscript {
            liveLines = []
            partialText = ""
            partialLanguage = nil
            elapsed = 0
            speakerSense = .pause
            liveSegments = []
            liveVoicePrints = [:]
            soundNotice = nil
            capturedSounds = []
            voiceActive = false
        } else {
            elapsed = max(0, now().timeIntervalSince(meeting.startedAt))
            capturedSounds = meeting.soundEvents ?? []
        }
        lastError = nil
        lastStopWarning = nil
        lastFinishedMeeting = nil
        isPausedForInterruption = false
        isListening = true
        listenStatus = "Preparing listening…"
        var live = meeting
        live.listeningWasActive = true
        live.lastLiveCaptureAt = now()
        activeMeeting = live
        store.upsert(live)
        if let name = live.audioFileName {
            store.protectRecordingAudio(named: name)
        }
        persistListenSnapshot(listeningActive: true, userStopped: false, interruptionPaused: false)
        watchAudioSession(source: source)
        TaktListenHints.terms = TaktListenHints.terms(from: store.knowledge)
        TaktListenStatusRelay.setHandler { [weak self] message in
            Task { @MainActor in
                self?.listenStatus = message
            }
        }
        TaktMeetingSampleStore.shared.start()
        startVoiceSense()
        startLiveDiarization()

        let recordingURL = meeting.audioFileName.map { store.audioFileURL(named: $0) }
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

        startClock()
    }

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = TaktBackgroundWorkPolicy.clockInterval(sceneIsActive: self?.sceneIsActive ?? true)
                try? await Task.sleep(for: .seconds(interval))
                guard let self, let startedAt = self.startedAt else { return }
                if TaktBackgroundWorkPolicy.shouldPublishUIClock(sceneIsActive: self.sceneIsActive) {
                    self.elapsed = max(0, self.now().timeIntervalSince(startedAt))
                }
                self.persistLiveCapture()
                if self.sceneIsActive {
                    TaktWidgetSyncService.syncMeeting(
                        title: self.activeMeeting?.title ?? "Meeting",
                        elapsed: self.elapsed,
                        listening: self.isListening,
                        startedAt: startedAt
                    )
                }
            }
        }
    }

    /// Writes the transcript so far, including a live partial, so a kill can recover it.
    func persistLiveCapture() {
        guard isCapturingMeeting, var meeting = activeMeeting else { return }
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
        meeting.soundEvents = capturedSounds
        meeting.lastLiveCaptureAt = now()
        meeting.listeningWasActive = true
        activeMeeting = meeting
        store.upsert(meeting)
        persistListenSnapshot()
    }

    private func persistListenSnapshot(
        listeningActive: Bool? = nil,
        userStopped: Bool? = nil,
        interruptionPaused: Bool? = nil
    ) {
        guard let meeting = activeMeeting, meeting.endedAt == nil else { return }
        let previous = liveListenStore.load()
        liveListenStore.save(
            TaktLiveListenSnapshot(
                meetingID: meeting.id,
                listeningActive: listeningActive ?? (isCapturingMeeting || previous?.listeningActive == true),
                userStopped: userStopped ?? previous?.userStopped ?? false,
                source: meeting.source,
                lastHeartbeatAt: now(),
                lastScenePhase: lastScenePhase,
                interruptionPaused: interruptionPaused ?? isPausedForInterruption
            )
        )
    }

    /// Pauses capture for a call or system interruption. The same meeting stays open.
    func pauseForInterruption(reason: TaktListenHaltReason) async {
        guard isListening, !isFinishing, !haltInFlight else { return }
        persistLiveCapture()
        if let startedAt {
            elapsed = max(0, now().timeIntervalSince(startedAt))
        }
        listenStatus = reason.pausedMessage
        lastError = nil
        await stopCaptureKeepingMeeting()
        isPausedForInterruption = true
        persistListenSnapshot(listeningActive: true, userStopped: false, interruptionPaused: true)
        TaktWidgetSyncService.syncMeeting(
            title: activeMeeting?.title ?? "Meeting",
            elapsed: elapsed,
            listening: true,
            startedAt: startedAt
        )
    }

    /// Resumes the same meeting after a call or system interruption.
    func resumeAfterInterruptionIfPossible() async {
        guard isPausedForInterruption, !isFinishing, let meeting = activeMeeting else { return }
        refreshHardware()
        let action = TaktListenInterruptionPolicy.interruptionAction(
            kind: .ended,
            source: meeting.source,
            magSafeConnected: hardware.connected,
            // After a call the record session is down, so listed MagSafe is
            // enough to attempt resume. Capture then fail-closes unless that
            // accessory is the current input.
            magSafeIsCurrentInput: meeting.source != .magSafeListener || hardware.connected,
            hasAudioInput: true
        )
        switch action {
        case .resume:
            isPausedForInterruption = false
            resumeListening(meeting)
            if isListening {
                listenStatus = "Listening again."
            } else {
                lastError = lastError ?? TaktListenHaltReason.audioInterrupted.userMessage
                persistLiveCaptureAfterHalt()
                persistListenSnapshot(listeningActive: false, userStopped: false, interruptionPaused: false)
                resumeDecision = .offerResume
            }
        case .halt(let reason):
            isPausedForInterruption = false
            await haltListening(reason: reason)
        case .pause, .none:
            break
        }
    }

    /// Stops capture and leaves the meeting unfinished. Never pretends listening continued.
    func haltListening(reason: TaktListenHaltReason) async {
        guard (isListening || isPausedForInterruption), !isFinishing, !haltInFlight else { return }
        haltInFlight = true
        persistLiveCapture()
        lastError = reason.userMessage
        listenStatus = reason.userMessage
        await stopCaptureKeepingMeeting()
        persistLiveCaptureAfterHalt()
        persistListenSnapshot(listeningActive: false, userStopped: false, interruptionPaused: false)
        TaktWidgetSyncService.endMeetingVisuals()
        haltInFlight = false
        resumeDecision = .offerResume
    }

    private func stopCaptureKeepingMeeting() async {
        let finishing = listenTask
        transcriber.requestStop()
        clockTask?.cancel()
        diarizeTask?.cancel()
        listenTask = nil
        clockTask = nil
        diarizeTask = nil
        stopWatchingAudioSession()
        isListening = false
        microphoneGate.release(.meeting)
        let flushWatch = Task {
            try? await Task.sleep(for: .seconds(8))
            finishing?.cancel()
        }
        await finishing?.value
        flushWatch.cancel()
        finishing?.cancel()
        if let name = activeMeeting?.audioFileName {
            TaktMeetingAudioLoader.mergeResumeSidecarIfNeeded(onto: store.audioFileURL(named: name))
            store.protectRecordingAudio(named: name)
        }
        stopVoiceSense()
        TaktMeetingSampleStore.shared.stop()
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
        meeting.soundEvents = capturedSounds
        meeting.endedAt = nil
        meeting.listeningWasActive = false
        meeting.lastLiveCaptureAt = now()
        activeMeeting = meeting
        store.upsert(meeting)
        isPausedForInterruption = false
    }

    /// Replaces one captured line with the words the user typed, then interprets again.
    func correctLine(meetingID: UUID, lineID: UUID, text: String) async -> TaktMeetingRecord? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.meetings.first { $0.id == meetingID } }
        guard var meeting = store.meetings.first(where: { $0.id == meetingID }) else { return nil }
        guard let index = meeting.lines.firstIndex(where: { $0.id == lineID }) else { return meeting }
        meeting.lines[index].text = trimmed
        meeting.lines[index].language = TaktSpokenLanguage.tagged(
            engineLanguage: meeting.lines[index].language,
            text: trimmed,
            previous: meeting.lines[index].language
        )
        store.upsert(meeting)
        let interpreted = await interpretAndLearn(meeting)
        if lastFinishedMeeting?.id == meetingID {
            lastFinishedMeeting = interpreted
        }
        return interpreted
    }

    /// Names one anonymous speaker across the live meeting. Empty clears the typed name.
    func renameLiveSpeaker(speakerIndex: Int, to name: String) {
        liveLines = TaktMeetingChat.rename(speakerIndex: speakerIndex, to: name, in: liveLines)
        guard var meeting = activeMeeting else { return }
        meeting.lines = liveLines
        activeMeeting = meeting
        store.upsert(meeting)
    }

    /// Stops capture, interprets the recording, and stores what was learned.
    @discardableResult
    func stopAndInterpret() async -> TaktMeetingRecord? {
        if isFinishing { return lastFinishedMeeting }
        guard isListening || isPausedForInterruption else { return lastFinishedMeeting }

        isFinishing = true
        stopPhase = .finishingTranscript
        stopProgressFraction = nil
        lastStopWarning = nil
        persistListenSnapshot(listeningActive: false, userStopped: true, interruptionPaused: false)

        if isListening {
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
        } else {
            clockTask?.cancel()
            diarizeTask?.cancel()
            clockTask = nil
            diarizeTask = nil
            isPausedForInterruption = false
            activeSource = nil
        }
        TaktListenStatusRelay.setHandler(nil)
        stopVoiceSense()
        if let name = activeMeeting?.audioFileName {
            TaktMeetingAudioLoader.mergeResumeSidecarIfNeeded(onto: store.audioFileURL(named: name))
            store.protectStoredAudio(named: name)
        }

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
        meeting.soundEvents = capturedSounds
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
        liveVoicePrints = [:]
        listenStatus = nil
        liveListenStore.clear()
        stopVoiceSense()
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
        if let name = recovered.audioFileName {
            store.protectStoredAudio(named: name)
        }
        lastFinishedMeeting = recovered
        liveListenStore.clear()
        stopVoiceSense()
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
        if liveListenStore.load()?.meetingID == meeting.id {
            liveListenStore.clear()
        }
        if activeMeeting?.id == meeting.id {
            activeMeeting = nil
            liveLines = []
            resumeDecision = .none
        }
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
                let interval = TaktBackgroundWorkPolicy.diarizationInterval(sceneIsActive: self.sceneIsActive)
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, self.isListening else { return }
                let window = TaktMeetingSampleStore.shared.snapshotSuffix(seconds: 30)
                guard window.samples.count >= Int(TaktAudioResampler.whisperSampleRate * 1.2) else { continue }
                let spans = await diarizer.diarize(samples: window.samples)
                guard !spans.isEmpty else { continue }
                let shifted = TaktSpeakerTurns.stitch(
                    existing: self.liveSegments,
                    incoming: spans,
                    windowStart: window.startOffset
                )
                // Returning voices keep their cluster even after the live RAM
                // window has dropped the earlier audio.
                var gallery = self.liveVoicePrints
                let rematched = TaktVoiceIdentity.remapReturningVoices(
                    shifted,
                    gallery: &gallery,
                    samples: window.samples,
                    sampleStart: window.startOffset
                )
                self.liveVoicePrints = gallery
                let identified = TaktVoiceIdentity.unify(
                    rematched,
                    samples: window.samples,
                    sampleStart: window.startOffset
                )
                self.applyLiveSegments(identified, windowStart: window.startOffset)
            }
        }
    }

    private func applyLiveSegments(_ spans: [TaktTimedSpeaker], windowStart: TimeInterval) {
        liveSegments.removeAll { $0.end >= windowStart }
        liveSegments.append(contentsOf: spans)
        guard let startedAt else { return }
        liveLines = TaktMeetingChat.restoreSpeakerLabels(
            from: liveLines,
            onto: labeledLiveLines(startedAt: startedAt)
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
        stopProgressFraction = nil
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
        recovered.soundEvents = capturedSounds.isEmpty ? recovered.soundEvents : capturedSounds
        return (recovered, lastStopWarning)
    }

    private func startVoiceSense() {
        TaktMeetingVoiceSense.shared.setUpdateHandler { [weak self] snapshot in
            Task { @MainActor in
                self?.applyVoiceSense(snapshot)
            }
        }
        TaktMeetingVoiceSense.shared.start()
    }

    private func stopVoiceSense() {
        let events = TaktMeetingVoiceSense.shared.stop()
        TaktMeetingVoiceSense.shared.setUpdateHandler(nil)
        if !events.isEmpty {
            capturedSounds = events
        }
        voiceActive = false
        soundNotice = nil
        guard var meeting = activeMeeting else { return }
        meeting.soundEvents = capturedSounds
        activeMeeting = meeting
        store.upsert(meeting)
    }

    private func applyVoiceSense(_ snapshot: TaktVoiceSenseSnapshot) {
        guard isListening else { return }
        let firstVoice = snapshot.voiceActive && !voiceActive
        soundNotice = snapshot.notice
        capturedSounds = snapshot.events
        voiceActive = snapshot.voiceActive
        if firstVoice {
            HapticsService.voiceDetected()
        }
        if var meeting = activeMeeting {
            meeting.soundEvents = capturedSounds
            activeMeeting = meeting
        }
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
        if let name = interpreted.audioFileName {
            store.protectStoredAudio(named: name)
        }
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
        stopProgressFraction = nil
    }

    /// Re-reads the on-device CAF on Stop when a recording exists. A live window
    /// that looks complete can still miss words. A trailing window is never stored
    /// as the whole meeting. The live transcript stays if the file re-read is empty
    /// or shorter.
    private func transcriptCoveringWholeRecording(
        meeting: TaktMeetingRecord,
        liveLines: [TaktTranscriptLine]
    ) async -> [TaktTranscriptLine] {
        let liveText = liveLines.filter(\.isFinal).map(\.text).joined(separator: " ")
        guard let name = meeting.audioFileName else { return liveLines }
        let url = store.audioFileURL(named: name)
        TaktMeetingAudioLoader.mergeResumeSidecarIfNeeded(onto: url)
        guard FileManager.default.fileExists(atPath: url.path) else { return liveLines }
        let duration = TaktMeetingAudioLoader.duration(of: url)
        guard duration > TaktTranscriptCoverage.shortRecordingSeconds else { return liveLines }
        let recordingChunks: [TaktTranscriptChunk]
        do {
            recordingChunks = try await transcriber.transcribeRecordingLines(at: url) { [weak self] fraction in
                Task { @MainActor in
                    self?.stopProgressFraction = fraction
                }
            }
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
            let fromFile = await diarizeRecording(meeting: meeting)
            if !fromFile.isEmpty {
                segments = fromFile
                sense = .diarization
            } else {
                let liveWindow = TaktMeetingSampleStore.shared.snapshot()
                if !liveWindow.isEmpty {
                    let full = await diarizer.diarize(samples: liveWindow)
                    if !full.isEmpty {
                        let offset = max(0, TaktMeetingSampleStore.shared.capturedDuration - Double(liveWindow.count) / TaktAudioResampler.whisperSampleRate)
                        segments = TaktVoiceIdentity.unify(
                            full.map {
                                TaktTimedSpeaker(
                                    clusterID: $0.clusterID,
                                    start: $0.start + offset,
                                    end: $0.end + offset
                                )
                            },
                            samples: liveWindow,
                            sampleStart: offset
                        )
                        sense = .diarization
                    }
                }
            }
        }
        var lines = TaktTranscriptTurns.assign(
            liveLines,
            meetingStartedAt: meeting.startedAt,
            segments: sense == .diarization ? segments : []
        )
        let samples = recordingSamples(for: meeting)
        if !samples.isEmpty {
            if sense != .diarization {
                lines = TaktVoiceIdentity.labelLinesByVoice(
                    lines,
                    samples: samples,
                    meetingStartedAt: meeting.startedAt
                )
            }
            if sense == .diarization {
                lines = TaktVoiceIdentity.confirmLineSpeakers(
                    lines,
                    samples: samples,
                    meetingStartedAt: meeting.startedAt
                )
            }
            lines = TaktVoiceIdentity.stabilizeLines(
                lines,
                samples: samples,
                meetingStartedAt: meeting.startedAt
            )
        }
        return (TaktSpeakerTurns.rebuildTurns(lines), sense)
    }

    private func labeledLiveLines(
        startedAt: Date,
        lines: [TaktTranscriptLine]? = nil
    ) -> [TaktTranscriptLine] {
        let source = lines ?? liveLines
        var assigned = TaktTranscriptTurns.assign(
            source,
            meetingStartedAt: startedAt,
            segments: liveSegments
        )
        let window = TaktMeetingSampleStore.shared.snapshot()
        let sampleStart = max(
            0,
            TaktMeetingSampleStore.shared.capturedDuration
                - Double(window.count) / TaktAudioResampler.whisperSampleRate
        )
        guard !window.isEmpty else { return TaktSpeakerTurns.rebuildTurns(assigned) }
        if liveSegments.isEmpty {
            assigned = TaktVoiceIdentity.labelLinesByVoice(
                assigned,
                samples: window,
                meetingStartedAt: startedAt,
                sampleStart: sampleStart
            )
        } else {
            assigned = TaktVoiceIdentity.confirmLineSpeakers(
                assigned,
                samples: window,
                meetingStartedAt: startedAt,
                sampleStart: sampleStart
            )
        }
        assigned = TaktVoiceIdentity.stabilizeLines(
            assigned,
            samples: window,
            meetingStartedAt: startedAt,
            sampleStart: sampleStart
        )
        // Lines whose audio has already left the live window keep the speaker
        // they were given while that audio was still in memory.
        let prior = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        let kept = assigned.map { line in
            let end = (line.spokenUntil ?? line.spokenAt).timeIntervalSince(startedAt)
            guard end < sampleStart, let old = prior[line.id] else { return line }
            var next = line
            next.speakerIndex = old.speakerIndex
            next.overlap = old.overlap
            return next
        }
        return TaktSpeakerTurns.rebuildTurns(kept)
    }

    /// Who is talking right now, so the partial line does not stay in the previous speaker's bubble.
    func partialSpeakerIndex() -> Int? {
        guard let startedAt, !liveSegments.isEmpty else {
            return liveLines.last?.speakerIndex
        }
        return TaktSpeakerTurns.speakerIndex(
            at: max(0, now().timeIntervalSince(startedAt)),
            lines: liveLines,
            meetingStartedAt: startedAt,
            segments: liveSegments
        ) ?? liveLines.last?.speakerIndex
    }

    private func recordingSamples(for meeting: TaktMeetingRecord) -> [Float] {
        if let name = meeting.audioFileName {
            let url = store.audioFileURL(named: name)
            if FileManager.default.fileExists(atPath: url.path) {
                let samples = TaktMeetingAudioLoader.mono16kSamples(from: url)
                if !samples.isEmpty { return samples }
            }
        }
        return TaktMeetingSampleStore.shared.snapshot()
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
        isPausedForInterruption = false
        activeSource = nil
        stopVoiceSense()
        TaktMeetingSampleStore.shared.stop()
        microphoneGate.release(.meeting)
        persistListenSnapshot(listeningActive: false, userStopped: false, interruptionPaused: false)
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
        liveVoicePrints = [:]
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

    /// One clustering pass when the recording fits in memory. Longer meetings
    /// stay in overlapping windows so the same voice can still be stitched.
    private func diarizeRecording(meeting: TaktMeetingRecord) async -> [TaktTimedSpeaker] {
        guard let name = meeting.audioFileName else { return [] }
        let url = store.audioFileURL(named: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let total = TaktMeetingAudioLoader.duration(of: url)
        guard total > 0 else { return [] }
        if total <= TaktMeetingAudioLoader.fullDiarizationSeconds {
            let samples = TaktMeetingAudioLoader.mono16kSamples(from: url)
            if !samples.isEmpty {
                let spans = await diarizer.diarize(samples: samples)
                return TaktVoiceIdentity.unify(spans, samples: samples)
            }
        }
        return await diarizeRecordingWindows(meeting: meeting)
    }

    private func diarizeRecordingWindows(meeting: TaktMeetingRecord) async -> [TaktTimedSpeaker] {
        guard let name = meeting.audioFileName else { return [] }
        let url = store.audioFileURL(named: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let total = TaktMeetingAudioLoader.duration(of: url)
        guard total > 0 else { return [] }
        var spans: [TaktTimedSpeaker] = []
        var gallery: [String: TaktVoicePrint] = [:]
        var start: TimeInterval = 0
        let window = TaktMeetingAudioLoader.diarizationWindowSeconds
        let hop = max(0.5, window - TaktMeetingAudioLoader.diarizationOverlapSeconds)
        while start < total {
            let samples = TaktMeetingAudioLoader.mono16kSamples(from: url, start: start, duration: window)
            if samples.isEmpty { break }
            let local = await diarizer.diarize(samples: samples)
            let stitched = TaktSpeakerTurns.stitch(
                existing: spans,
                incoming: local,
                windowStart: start
            )
            let rematched = TaktVoiceIdentity.remapReturningVoices(
                stitched,
                gallery: &gallery,
                samples: samples,
                sampleStart: start
            )
            spans.append(contentsOf: rematched)
            if start + window >= total { break }
            start += hop
        }
        // Merge returning voices across windows. A window-local pass cannot see
        // the earlier speaker, so a two-person meeting can otherwise reach Speaker 11.
        let samples = TaktMeetingAudioLoader.mono16kSamples(from: url)
        guard !samples.isEmpty else { return spans }
        return TaktVoiceIdentity.unify(spans, samples: samples)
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
                guard let self, self.isListening || self.isPausedForInterruption else { return }
                await self.pauseForInterruption(reason: .mediaServicesReset)
                await self.resumeAfterInterruptionIfPossible()
            }
        }
        _ = source
    }

    private func handleRouteChange() {
        applyRouteChange(
            hasAudioInput: !(AVAudioSession.sharedInstance().currentRoute.inputs.isEmpty)
        )
    }

    /// Route-change policy used while a meeting is capturing. Tests pass the
    /// input flag so they do not need a live `AVAudioSession`.
    func applyRouteChange(hasAudioInput: Bool) {
        refreshHardware()
        guard isListening || isPausedForInterruption, let source = activeSource else { return }
        restoreMagSafeInputIfNeeded(for: source)
        let action = TaktListenInterruptionPolicy.routeChangeAction(
            source: source,
            magSafeConnected: hardware.connected,
            magSafeIsCurrentInput: magSafeIsActiveInput(for: source),
            hasAudioInput: hasAudioInput
        )
        if case .halt(let reason) = action {
            Task { await haltListening(reason: reason) }
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard isListening || isPausedForInterruption, let source = activeSource ?? activeMeeting?.source else { return }
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
        let kind: TaktListenInterruptionPolicy.Kind = type == .ended ? .ended : .began
        refreshHardware()
        let hasInput = !(AVAudioSession.sharedInstance().currentRoute.inputs.isEmpty)
        let reasonHint = interruptionReason(from: note)
        let magSafeCurrent: Bool
        if kind == .ended, source == .magSafeListener {
            // Session may still be down; capture verifies current input on resume.
            magSafeCurrent = hardware.connected
        } else {
            magSafeCurrent = magSafeIsActiveInput(for: source)
        }
        let action = TaktListenInterruptionPolicy.interruptionAction(
            kind: kind,
            source: source,
            magSafeConnected: hardware.connected,
            magSafeIsCurrentInput: magSafeCurrent,
            hasAudioInput: hasInput || kind == .began
        )
        Task {
            switch action {
            case .pause:
                await pauseForInterruption(reason: reasonHint)
            case .resume:
                await resumeAfterInterruptionIfPossible()
            case .halt(let reason):
                await haltListening(reason: reason)
            case .none:
                break
            }
        }
    }

    private func interruptionReason(from note: Notification) -> TaktListenHaltReason {
        if #available(iOS 14.5, *) {
            let raw = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            if raw == AVAudioSession.InterruptionReason.default.rawValue {
                return .phoneCall
            }
        }
        return .audioInterrupted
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
        if listenStatus == "Preparing listening…"
            || listenStatus == "Trying another listening path on this iPhone."
            || listenStatus == "Using Apple on-device speech."
            || listenStatus == "Voice detected."
            || listenStatus == "Music detected." {
            listenStatus = "Listening."
        }
        if chunk.isFinal {
            let spokenAt: Date
            if let offset = chunk.audioOffset, let startedAt {
                spokenAt = startedAt.addingTimeInterval(max(0, offset))
            } else {
                spokenAt = now()
            }
            let spokenUntil: Date
            if let end = chunk.audioEnd, let startedAt {
                spokenUntil = startedAt.addingTimeInterval(max(chunk.audioOffset ?? 0, end))
            } else {
                spokenUntil = spokenAt
            }
            var line = TaktTranscriptLine(
                spokenAt: spokenAt,
                text: text,
                isFinal: true,
                language: chunk.language,
                spokenUntil: spokenUntil
            )
            var lines = liveLines
            lines.append(line)
            if let startedAt {
                lines = TaktMeetingChat.restoreSpeakerLabels(
                    from: lines,
                    onto: labeledLiveLines(startedAt: startedAt, lines: lines)
                )
            }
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
