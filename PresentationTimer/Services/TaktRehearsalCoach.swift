import AVFoundation
import Foundation

/// The rehearsal coach: listens while you present, tracks which talking points have
/// actually been said, and interrupts — sparingly — when the clock and the coverage
/// disagree. All judgment lives in `TaktCoachPolicy` (pure); this class is the
/// conductor wiring the seams together against a live `TimerEngine`:
///
///     TaktSpeechTranscribing (ears) ─▶ TaktCoverageTracker ─▶ TaktCoachPolicy ─▶ TaktCoachAnnouncing (mouth)
///                  │                        ▲                       ▲
///                  └─ TaktRAGStore (upsert) │                       │
///     retrieve only on an intervention      1 Hz beat reads engine timing
///     (never on the beat — RAG is not a clock)
///
/// Interruptions stay within the policy's grace/cooldown budget, speech recognition is
/// on-device, and everything stops the moment the run does.
@MainActor
final class TaktRehearsalCoach: ObservableObject {
    /// The most recent intervention delivered (for a subtle on-screen echo of the voice cue).
    @Published private(set) var lastIntervention: TaktCoachIntervention?
    @Published private(set) var interventionCount: Int = 0
    /// True while the transcriber stream is live.
    @Published private(set) var isListening = false
    /// Coverage of the slide currently being presented, refreshed on each beat.
    @Published private(set) var liveCoverage: TaktSlideCoverage?
    /// Human-readable failure (permissions, unavailable recognizer) for the UI to surface.
    @Published private(set) var lastError: String?
    /// Hits from the last intervention retrieve — empty until the coach actually speaks.
    @Published private(set) var lastRetrieval: TaktRAGResult?

    private let engine: TimerEngine
    private let transcriber: any TaktSpeechTranscribing
    private let announcer: any TaktCoachAnnouncing
    private let configuration: TaktCoachConfiguration

    private var tracker: TaktCoverageTracker?
    private var rag = TaktInMemoryRAGStore()
    private var earsTask: Task<Void, Never>?
    private var beatTask: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    /// Cooldown clock, scoped to the current slide (reset on slide change).
    private var elapsedAtLastIntervention: TimeInterval?
    private var observedSegmentIndex: Int?
    /// Called when coaching actually ends, including a completed talk while the session is minimized.
    var onStopped: (() -> Void)?

    init(
        engine: TimerEngine,
        transcriber: any TaktSpeechTranscribing,
        announcer: any TaktCoachAnnouncing,
        configuration: TaktCoachConfiguration = .init()
    ) {
        self.engine = engine
        self.transcriber = transcriber
        self.announcer = announcer
        self.configuration = configuration
    }

    deinit {
        earsTask?.cancel()
        beatTask?.cancel()
    }

    /// Begins listening and coaching for `deck` against the engine's active run.
    /// Safe to call again to restart with a fresh deck.
    func startCoaching(deck: TaktPitchDeck) {
        stopCoaching(notify: false)
        tracker = TaktCoverageTracker(deck: deck)
        rag.reset()
        rag.upsert(contentsOf: TaktRAGCorpusBuilder.chunks(from: deck))
        lastIntervention = nil
        interventionCount = 0
        liveCoverage = nil
        lastError = nil
        lastRetrieval = nil
        elapsedAtLastIntervention = nil
        observedSegmentIndex = engine.currentSegmentIndex
        isListening = true
        watchAudioInterruptions()

        earsTask = Task { [weak self, transcriber] in
            do {
                for try await chunk in transcriber.transcriptStream() {
                    if Task.isCancelled { break }
                    self?.ingest(chunk)
                }
            } catch is CancellationError {
                // Expected on stop.
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.lastError = Self.describe(error)
                self.stopCoaching()
            }
        }

        beatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.beat()
            }
        }
    }

    /// Stops listening, silences the coach, and keeps the last coverage snapshot for recap.
    func stopCoaching() {
        stopCoaching(notify: true)
    }

    private func watchAudioInterruptions() {
        stopWatchingAudioInterruptions()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isListening else { return }
                self.lastError = "The vocal coach stopped because audio was interrupted."
                self.stopCoaching()
            }
        }
    }

    private func stopWatchingAudioInterruptions() {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
    }

    private func stopCoaching(notify: Bool) {
        let wasListening = isListening
        earsTask?.cancel()
        beatTask?.cancel()
        earsTask = nil
        beatTask = nil
        announcer.hush()
        stopWatchingAudioInterruptions()
        isListening = false
        if notify, wasListening {
            onStopped?()
        }
    }

    // MARK: - Ears

    private func ingest(_ chunk: TaktTranscriptChunk) {
        // Only running time counts as rehearsal — paused chatter is not content.
        guard engine.runState == .running else { return }
        let slide = engine.currentSegmentIndex
        tracker?.ingest(transcript: chunk.text, slideIndex: slide)
        // One transcript slot per slide: partials replace, they never accumulate.
        rag.upsert(TaktRAGCorpusBuilder.transcriptChunk(slideIndex: slide, text: chunk.text))
    }

    // MARK: - Judgment beat (1 Hz, aligned with the countdown UI beat)

    private func beat() {
        switch engine.runState {
        case .running:
            break
        case .paused:
            return
        case .idle, .completed:
            stopCoaching()
            return
        }

        let record = engine.recordTiming()
        let slideIndex = record.segmentIndex
        if slideIndex != observedSegmentIndex {
            observedSegmentIndex = slideIndex
            elapsedAtLastIntervention = nil
            announcer.hush() // a stale correction must not chase the next slide
        }

        guard let tracker else { return }
        let coverage = tracker.coverage(for: slideIndex)
        liveCoverage = coverage

        let input = TaktCoachInput(
            segmentElapsed: record.elapsedInSegment,
            segmentDuration: record.segmentDuration,
            coverage: coverage,
            elapsedAtLastIntervention: elapsedAtLastIntervention
        )
        guard let intervention = TaktCoachPolicy.evaluate(input, configuration: configuration) else { return }

        announcer.announce(intervention)
        lastIntervention = intervention
        interventionCount += 1
        elapsedAtLastIntervention = record.elapsedInSegment
        // Retrieval is gated on an actual interruption — not the 1 Hz beat.
        lastRetrieval = rag.retrieve(
            TaktRAGQuery(
                text: retrievalQuery(for: intervention, coverage: coverage),
                topK: 3,
                minScore: 0.12,
                slideIndex: slideIndex,
                kinds: [.talkingPoint, .hook, .transition]
            )
        )
    }

    private func retrievalQuery(for intervention: TaktCoachIntervention, coverage: TaktSlideCoverage) -> String {
        switch intervention {
        case .missedPoint(let point):
            return point
        case .paceBehind(_, let uncoveredPoint):
            return uncoveredPoint ?? coverage.firstUncoveredPoint ?? TaktCoachPhrases.phrase(for: intervention)
        case .wrapUp, .paceAhead:
            return coverage.firstUncoveredPoint ?? TaktCoachPhrases.phrase(for: intervention)
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error as? TaktTranscriberError {
        case .microphoneDenied:
            return "Microphone access was denied — enable it in Settings to rehearse with the coach."
        case .speechRecognitionDenied:
            return "Speech recognition permission was denied — enable it in Settings to rehearse with the coach."
        case .recognizerUnavailable:
            return "Speech recognition isn't available right now. Try again in a moment."
        case .onDeviceRecognitionUnsupported:
            return "This device can't transcribe on-device for the current locale, so the coach stayed silent rather than upload your rehearsal."
        case .localModelsUnavailable:
            return "The local transcription model could not be loaded, so the coach stayed silent rather than upload your rehearsal."
        case .noOnDeviceEngineAvailable:
            return "No on-device transcription engine is available, so the coach stayed silent rather than upload your rehearsal."
        case nil:
            return TaktUserFacingSpeechCopy.sanitized(
                "The coach's ears stopped unexpectedly: \(error.localizedDescription)",
                fallback: "The coach's ears stopped unexpectedly. Rehearsal audio stayed on this iPhone."
            )
        }
    }
}
