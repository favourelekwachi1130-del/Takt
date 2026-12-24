import AVFoundation
import SwiftUI

struct RunSessionView: View {
    let preset: Preset
    var onMinimize: () -> Void
    var onEnd: () -> Void
    var onRecordCompletion: () -> Void

    @EnvironmentObject private var timerEngine: TimerEngine
    @EnvironmentObject private var rehearsalCoach: TaktRehearsalCoach
    @EnvironmentObject private var microphoneGate: TaktMicrophoneGate
    @EnvironmentObject private var meetingAssistant: TaktMeetingAssistant
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(TaktUserSettings.coachEnabledKey) private var coachDefaultEnabled = false
    @State private var coachEnabled = false
    @State private var coachError: String?

    private let notifications = NotificationCueScheduler()

    @AppStorage(TaktUserSettings.startCountdownRitualKey) private var countdownRitualEnabled = true

    @State private var showSessionSummary = false
    @State private var summaryRehearsalRows: [SessionRehearsalRow] = []
    @State private var audioOutputLabel = AudioOutputDescriber.currentOutputLabel()
    /// Local 1 Hz invalidation for the countdown/ring; the engine intentionally does not
    /// publish per-second elapsed (see `TimerEngine.elapsedInCurrentSegment`).
    @State private var secondBeat = 0

    @State private var prelaunch: Prelaunch = .live
    @State private var launchTask: Task<Void, Never>?
    @State private var confirmEndTalk = false
    /// Prevents a second `onAppear` from starting the talk again after it finishes.
    @State private var didBeginSession = false

    private enum Prelaunch: Equatable {
        case countdown(Int)
        case go
        case live
    }

    var body: some View {
        NavigationStack {
            ZStack {
                TaktTheme.rootBackdrop(for: colorScheme)
                    .ignoresSafeArea()

                VStack(spacing: 28) {
                    if timerEngine.runState == .completed {
                        completionBlock
                    } else {
                        activeTimerBlock
                    }
                }
                .padding(24)

                if prelaunch != .live {
                    prelaunchOverlay
                }
            }
            .navigationTitle("Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onMinimize()
                    } label: {
                        Label("Minimize", systemImage: "chevron.down")
                    }
                    .tint(TaktTheme.accent)
                    .disabled(prelaunch != .live)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("End talk", role: .destructive) {
                        confirmEndTalk = true
                    }
                }
            }
        }
        .confirmationDialog("End this talk?", isPresented: $confirmEndTalk, titleVisibility: .visible) {
            Button("End talk", role: .destructive) {
                Task { notifications.cancelAll() }
                launchTask?.cancel()
                onEnd()
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("The timer stops and this run is discarded unless you already finished and saved the recap.")
        }
        .sheet(isPresented: $showSessionSummary) {
            SessionSummaryView(
                presetName: preset.name,
                segmentCount: timerEngine.segments.count,
                wallSeconds: timerEngine.recordedTiming?.sessionWallElapsed ?? timerEngine.sessionWallElapsed(),
                plannedTotalSeconds: timerEngine.plannedTalkDuration,
                rehearsalRows: TaktUserSettings.rehearsalModeEnabled ? summaryRehearsalRows : nil,
                onDone: {
                    showSessionSummary = false
                    onRecordCompletion()
                    Task { notifications.cancelAll() }
                    onEnd()
                }
            )
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            CrashReporting.breadcrumb("run_session_appear")
            switch timerEngine.runState {
            case .running, .paused:
                prelaunch = .live
                coachEnabled = rehearsalCoach.isListening
            case .completed:
                // Session already finished — show recap UI only (Save & close). Never reload preset or restart countdown.
                prelaunch = .live
                rehearsalCoach.stopCoaching()
                microphoneGate.release(.coach)
                coachEnabled = false
            case .idle:
                guard !didBeginSession else { break }
                didBeginSession = true
                coachEnabled = coachDefaultEnabled
                timerEngine.loadPreset(preset)
                if countdownRitualEnabled {
                    prelaunch = .countdown(3)
                    startLaunchSequence()
                } else {
                    prelaunch = .live
                    beginRunningSession()
                }
            }
            refreshClock()
        }
        // Do not cancel `launchTask` here — this also runs when minimizing (fullScreenCover dismisses).
        // Cancelling would abort countdown / never call `start()`. Cancel only from "End talk".
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshClock()
                Task { await notifications.reschedule(engine: timerEngine) }
            } else if phase == .background {
                _ = timerEngine.recordTiming()
                Task { await notifications.reschedule(engine: timerEngine) }
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            refreshClock(now: now)
            syncWidgets()
        }
        // Audio route changes are rare — observe instead of polling AVAudioSession every second.
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            audioOutputLabel = AudioOutputDescriber.currentOutputLabel()
        }
        // Widgets / Live Activity while this view is full-screen (mini-bar overlay covers
        // the minimized case). Fingerprint-gated: a no-op unless the session changed.
        .onChange(of: timerEngine.runState) { _, state in
            syncWidgets()
            if state == .completed {
                rehearsalCoach.stopCoaching()
                microphoneGate.release(.coach)
            }
        }
        .onChange(of: timerEngine.currentSegmentIndex) { _, _ in syncWidgets() }
    }

    private func syncWidgets() {
        TaktWidgetSyncService.syncSession(engine: timerEngine, preset: preset, sessionActive: true)
    }

    private var prelaunchOverlay: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.55 : 0.35)
                .ignoresSafeArea()

            Group {
                switch prelaunch {
                case .countdown(let n):
                    Text("\(n)")
                        .font(.system(size: 120, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 1.12).combined(with: .opacity),
                            removal: .scale(scale: 0.88).combined(with: .opacity)
                        ))
                case .go:
                    Text("Go")
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .foregroundStyle(TaktTheme.primaryFill)
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                case .live:
                    EmptyView()
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.72), value: prelaunch)
        }
        .accessibilityHidden(true)
    }

    private func startLaunchSequence() {
        launchTask?.cancel()
        launchTask = Task { @MainActor in
            for n in (1...3).reversed() {
                guard !Task.isCancelled else { return }
                prelaunch = .countdown(n)
                HapticsService.countdownBeat()
                try? await Task.sleep(nanoseconds: 850_000_000)
            }
            guard !Task.isCancelled else { return }
            prelaunch = .go
            HapticsService.playFirstCue(intensity: TaktUserSettings.hapticIntensity)
            beginRunningSession()
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                prelaunch = .live
            }
        }
    }

    private func startCoachIfPossible() {
        coachError = nil
        if meetingAssistant.isListening {
            coachEnabled = false
            coachError = "Stop the meeting recording before turning on the vocal coach."
            return
        }
        guard microphoneGate.acquire(.coach) else {
            coachEnabled = false
            coachError = "The microphone is already in use."
            return
        }
        rehearsalCoach.startCoaching(deck: TaktCoachDeckBuilder.deck(from: preset))
    }

    private func beginRunningSession() {
        guard timerEngine.runState == .idle else { return }
        timerEngine.start()
        refreshClock()
        if coachEnabled {
            startCoachIfPossible()
        }
        Task {
            guard TaktUserSettings.backgroundNotificationsEnabled else {
                notifications.cancelAll()
                return
            }
            _ = await notifications.requestAuthorizationIfNeeded()
            await notifications.reschedule(engine: timerEngine)
        }
    }

    private var activeTimerBlock: some View {
        let phase = TaktTheme.sessionRingPhase(engine: timerEngine, preset: preset)
        let ringColor = TaktTheme.sessionRingColor(for: phase)

        return VStack(spacing: 20) {
            segmentTimelineStrip

            VStack(spacing: 6) {
                Text(currentTitle)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.7)

                Text("Planned \(plannedSegmentLabel)")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))

                if let next = nextSegmentTitle {
                    Text("Next: \(next)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                }

                let note = timerEngine.currentSegment?.speakerNote.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !note.isEmpty {
                    Text(note)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }

                Toggle("Vocal coach", isOn: $coachEnabled)
                    .tint(TaktTheme.accent)
                    .onChange(of: coachEnabled) { _, enabled in
                        if enabled {
                            startCoachIfPossible()
                        } else {
                            rehearsalCoach.stopCoaching()
                            microphoneGate.release(.coach)
                        }
                    }
                if let coverage = rehearsalCoach.liveCoverage {
                    Text("Covered \(Int((coverage.coveredFraction * 100).rounded()))% of this slide")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let intervention = rehearsalCoach.lastIntervention {
                    Text(TaktCoachPhrases.phrase(for: intervention))
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                if let coachError {
                    Text(coachError)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let lastError = rehearsalCoach.lastError {
                    Text(lastError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            phaseHint(for: phase)

            ZStack {
                Circle()
                    .stroke(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.12), lineWidth: 14)
                    .frame(width: 220, height: 220)
                Circle()
                    .trim(from: 0, to: segmentRingProgress)
                    .stroke(
                        ringColor,
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: 220, height: 220)
                    .animation(.easeInOut(duration: 0.35), value: phase)
                VStack(spacing: 6) {
                    Text(timeRemainingLabel)
                        .font(.system(size: 46, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text(segmentProgressLabel)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                    Text("Talk \(talkRemainingLabel) left")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                }
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(timerAccessibilityLabel)
            .accessibilityAddTraits(.updatesFrequently)

            Text(audioOutputLabel)
                .font(.caption2.weight(.medium))
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))

            Group {
                if timerEngine.runState == .running {
                    Button {
                        timerEngine.pause()
                        refreshClock()
                        Task { notifications.cancelAll() }
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(TaktTimerControlStyle(filled: true, fillColor: TaktTheme.primaryFill))
                } else if timerEngine.runState == .paused {
                    Button {
                        timerEngine.resume()
                        refreshClock()
                        Task { await notifications.reschedule(engine: timerEngine) }
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                            .font(.title3.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                    }
                    .buttonStyle(TaktTimerControlStyle(filled: true, fillColor: ringColor))
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: 10, y: 5)
                }

                if timerEngine.runState == .running || timerEngine.runState == .paused {
                    Button {
                        let cues = timerEngine.skipToNextSegment()
                        refreshClock()
                        handle(cues: cues)
                    } label: {
                        Label(skipButtonTitle, systemImage: "forward.end.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(TaktTimerControlStyle(filled: false))
                    .accessibilityHint("Records the time spent on this segment and moves on.")
                }
            }
        }
    }

    @ViewBuilder
    private func phaseHint(for phase: TaktTheme.SessionRingPhase) -> some View {
        let isLastSegment = preset.segments.indices.contains(timerEngine.currentSegmentIndex)
            && timerEngine.currentSegmentIndex >= preset.segments.count - 1
        let text: String = {
            switch phase {
            case .steady: return "In rhythm"
            case .pacing: return "Pacing zone — after first cue"
            case .finalStretch:
                return isLastSegment
                    ? "Home stretch — last segment"
                    : "Final stretch — after second cue"
            }
        }()
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(TaktTheme.cardBackground(for: colorScheme).opacity(0.9))
                    .overlay(Capsule().stroke(TaktTheme.cardBorder(for: colorScheme), lineWidth: 1))
            )
    }

    private var segmentTimelineStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(preset.segments.enumerated()), id: \.element.id) { index, seg in
                        let isCurrent = index == timerEngine.currentSegmentIndex
                        let isPast = index < timerEngine.currentSegmentIndex
                        Text(seg.title)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    isCurrent
                                        ? TaktTheme.accent.opacity(colorScheme == .dark ? 0.35 : 0.22)
                                        : TaktTheme.cardBackground(for: colorScheme)
                                )
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isCurrent ? TaktTheme.accent.opacity(0.9) : TaktTheme.cardBorder(for: colorScheme),
                                        lineWidth: isCurrent ? 1.5 : 1
                                    )
                            )
                            .foregroundStyle(isPast ? TaktTheme.secondaryLabel(for: colorScheme) : .primary)
                            .opacity(isPast ? 0.65 : 1)
                            .id(index)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: timerEngine.currentSegmentIndex) { _, idx in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(idx, anchor: .center)
                }
            }
        }
    }

    private var completionBlock: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(TaktTheme.primaryFill)
                .symbolRenderingMode(.hierarchical)

            Text("Talk complete")
                .font(.title.weight(.bold))

            Text("Review your recap and save it to your stats.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))

            Button {
                _ = timerEngine.recordTiming()
                summaryRehearsalRows = SessionRehearsalRow.build(
                    segments: timerEngine.segments,
                    actuals: timerEngine.recordedTiming?.completedSegmentActualElapsed
                        ?? timerEngine.completedSegmentActualElapsed
                )
                showSessionSummary = true
            } label: {
                Text("Save & close")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
            .buttonStyle(TaktTimerDoneStyle())
        }
    }

    private var currentTitle: String {
        timerEngine.currentSegment?.title ?? preset.name
    }

    private var nextSegmentTitle: String? {
        let next = timerEngine.currentSegmentIndex + 1
        guard timerEngine.segments.indices.contains(next) else { return nil }
        return timerEngine.segments[next].title
    }

    private var plannedSegmentLabel: String {
        TaktTimeDisplay.elapsedClock(timerEngine.currentSegmentDuration)
    }

    private var skipButtonTitle: String {
        let last = timerEngine.currentSegmentIndex >= max(timerEngine.segments.count - 1, 0)
        return last ? "Finish talk" : "Next segment"
    }

    private var timerAccessibilityLabel: String {
        let state: String = {
            switch timerEngine.runState {
            case .running: return "Running"
            case .paused: return "Paused"
            case .completed: return "Complete"
            case .idle: return "Ready"
            }
        }()
        return "\(state). \(currentTitle). \(timeRemainingLabel) left in this segment. Talk \(talkRemainingLabel) left. \(segmentProgressLabel)."
    }

    /// Reads `secondBeat` so the ring and digits refresh on the same 1 Hz sample.
    private var segmentRingProgress: Double {
        _ = secondBeat
        return timerEngine.recordedTiming?.progressInSegment ?? timerEngine.progressInSegment
    }

    private var timeRemainingLabel: String {
        _ = secondBeat
        return timerEngine.recordedTiming?.segmentClock ?? TaktTimeDisplay.clock(timerEngine.remainingInSegment)
    }

    private var talkRemainingLabel: String {
        _ = secondBeat
        return timerEngine.recordedTiming?.talkClock ?? TaktTimeDisplay.clock(timerEngine.remainingInTalk)
    }

    private func refreshClock(now: Date = .now) {
        secondBeat &+= 1
        let cues = timerEngine.tick(now: now)
        handle(cues: cues)
        if !cues.isEmpty {
            Task { await notifications.reschedule(engine: timerEngine) }
        }
    }

    private var segmentProgressLabel: String {
        let idx = timerEngine.currentSegmentIndex + 1
        let total = max(timerEngine.segments.count, 1)
        return "Segment \(idx) of \(total)"
    }

    private func handle(cues: [TimerCue]) {
        let hi = TaktUserSettings.hapticIntensity
        for cue in cues {
            switch cue {
            case .firstPacing:
                HapticsService.playFirstCue(intensity: hi)
                CueSoundPlayer.playFirstCue()
            case .secondPacing:
                HapticsService.playSecondCue(intensity: hi)
                CueSoundPlayer.playSecondCue()
            case .segmentEnd:
                HapticsService.playSegmentEnd(intensity: hi)
                CueSoundPlayer.playSegmentEnd()
            case .sessionComplete:
                HapticsService.playSessionComplete(intensity: hi)
                CueSoundPlayer.playSessionComplete()
                Task { notifications.cancelAll() }
                syncWidgets()
            }
        }
    }
}

private struct TaktTimerControlStyle: ButtonStyle {
    var filled: Bool
    var fillColor: Color = TaktTheme.primaryFill
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? (colorScheme == .dark ? Color.black : Color.white) : TaktTheme.accent)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(fillColor)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(TaktTheme.accent.opacity(filled ? 0 : 0.45), lineWidth: filled ? 0 : 1.5)
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

private struct TaktTimerDoneStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.black)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(TaktTheme.primaryFill)
                    .opacity(configuration.isPressed ? 0.88 : 1)
            )
    }
}

#Preview {
    let engine = TimerEngine()
    RunSessionView(
        preset: .sample,
        onMinimize: {},
        onEnd: {},
        onRecordCompletion: {}
    )
    .environmentObject(engine)
    .environmentObject(TaktRehearsalCoach(engine: engine, transcriber: TaktSpeechTranscriber(), announcer: TaktVoiceCoachAnnouncer()))
    .environmentObject(TaktMicrophoneGate())
    .environmentObject(TaktMeetingAssistant(store: TaktMeetingStore()))
}
