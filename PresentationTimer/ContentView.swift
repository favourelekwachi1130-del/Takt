import SwiftUI
import UIKit

struct ContentView: View {
    /// Plain reference (not `@EnvironmentObject`): the engine publishes on every segment
    /// transition, and subscribing here would re-render the entire TabView shell each time.
    /// Live 1 Hz UI lives in `MiniTimerOverlay` / `RunSessionView`, which opt in locally.
    let timerEngine: TimerEngine
    /// Plain reference: meeting elapsed publishes at 1 Hz, and the tab shell must not
    /// re-render on that beat. Meetings UI observes the assistant locally.
    let meetingAssistant: TaktMeetingAssistant
    let rehearsalCoach: TaktRehearsalCoach
    let microphoneGate: TaktMicrophoneGate

    @EnvironmentObject private var presetStore: PresetStore
    @EnvironmentObject private var sessionStats: SessionStats
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.taktLaunchSplashDismissed) private var launchSplashDismissed
    @AppStorage("taktAppearance") private var appearanceRaw = "dark"
    @AppStorage(TaktUserSettings.accentPaletteKey) private var accentPaletteRaw = TaktAccentPalette.tangerine.rawValue
    @AppStorage(TaktUserSettings.miniBarExtraBottomKey) private var miniBarExtraBottom = 12.0

    /// Set whenever a talk is active (minimized or full-screen); drives the mini bar + engine binding.
    @State private var activeRunPreset: Preset?
    /// When non-nil, the live session UI is full-screen. When nil but `activeRunPreset` is set, user minimized.
    @State private var presentedRunSession: Preset?
    @State private var showDNDGate = false
    @State private var pendingRunPreset: Preset?
    @State private var selectedTab = 0
    @State private var meetingMicAlert = false
    @State private var showSettings = false

    private var preferredScheme: ColorScheme? {
        switch appearanceRaw {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    /// Mini bar only when a session exists and the user is not in the full-screen timer.
    private var showMiniTimer: Bool {
        activeRunPreset != nil && presentedRunSession == nil
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            TaktHomeView()
                .tabItem {
                    Label("Talks", systemImage: "timer")
                }
                .tag(0)

            PresetListView()
                .tabItem {
                    Label("Plans", systemImage: "list.bullet")
                }
                .tag(1)

            TaktMeetingsView()
                .tabItem {
                    Label("Meetings", systemImage: "waveform")
                }
                .tag(2)
        }
        .id(accentPaletteRaw)
        .tint(TaktTheme.accent)
        .background(TaktTheme.rootBackdrop(for: colorScheme).ignoresSafeArea())
        .overlay {
            if showMiniTimer, let preset = activeRunPreset {
                MiniTimerOverlay(
                    preset: preset,
                    extraBottomLift: CGFloat(miniBarExtraBottom),
                    onOpen: {
                        presentedRunSession = activeRunPreset
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(2)
                .allowsHitTesting(true)
            }
        }
        .preferredColorScheme(preferredScheme)
        .environment(\.taktHasActiveSession, activeRunPreset != nil)
        .environment(\.taktSelectTab, { index in
            selectedTab = index
        })
        .environment(\.taktOpenSettings, {
            showSettings = true
        })
        .sheet(isPresented: $showSettings) {
            TaktSettingsView(showsDoneButton: true)
        }
        .environment(\.taktLaunchPresentation, { preset in
            beginRunIfAllowed(with: preset)
        })
        .environment(\.taktOpenTimerFullScreen, {
            if let p = activeRunPreset {
                presentedRunSession = p
            }
        })
        .alert("Meeting is listening", isPresented: $meetingMicAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Stop the meeting recording before starting a talk. Both need the microphone.")
        }
        .sheet(isPresented: $showDNDGate) {
            DNDGateView(isPresented: $showDNDGate) {
                guard let p = pendingRunPreset else { return }
                commitRun(with: p)
                pendingRunPreset = nil
            }
        }
        .fullScreenCover(item: $presentedRunSession, onDismiss: {
            // Minimize: `presentedRunSession` is already nil; keep `activeRunPreset` + engine until End talk.
        }) { preset in
            RunSessionView(
                preset: preset,
                onMinimize: { presentedRunSession = nil },
                onEnd: {
                    endRun()
                },
                onRecordCompletion: {
                    sessionStats.recordPresentationCompleted()
                }
            )
        }
        .onAppear {
            TaktLiveSessionCommand.startObserving()
            clearOrphanedLiveActivitiesIfIdle()
            consumePendingLiveSession()
            if launchSplashDismissed {
                runPostSplashForegroundWork()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            TaktWidgetSyncService.endSessionVisuals()
            TaktWidgetSyncService.endMeetingVisuals()
        }
        .onReceive(NotificationCenter.default.publisher(for: TaktLiveSessionCommand.pauseNotification)) { _ in
            applyLiveSessionPause()
        }
        .onReceive(NotificationCenter.default.publisher(for: TaktLiveSessionCommand.resumeNotification)) { _ in
            applyLiveSessionResume()
        }
        .onReceive(NotificationCenter.default.publisher(for: .taktOpenLiveSession)) { note in
            openLiveSession(from: note.object as? String)
        }
        .onChange(of: launchSplashDismissed) { _, dismissed in
            guard dismissed else { return }
            consumePendingLiveSession()
            runPostSplashForegroundWork()
        }
        .background {
            TaktMeetingLiveActivitySync(assistant: meetingAssistant, accentPaletteRaw: accentPaletteRaw)
        }
        .onChange(of: accentPaletteRaw) { _, _ in
            TaktAppIconSync.applyCurrentPalette()
            if let p = activeRunPreset {
                TaktWidgetSyncService.syncSession(engine: timerEngine, preset: p, sessionActive: true)
            }
        }
        .onChange(of: presentedRunSession) { _, _ in
            guard let p = activeRunPreset else { return }
            TaktWidgetSyncService.syncSession(engine: timerEngine, preset: p, sessionActive: true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                presetStore.refreshFromCloudIfNeeded()
                meetingAssistant.refreshHardware()
                clearOrphanedLiveActivitiesIfIdle()
            } else if phase == .background {
                presetStore.flushSaves()
            }
            if meetingAssistant.isListening {
                TaktWidgetSyncService.syncMeeting(
                    title: meetingAssistant.activeMeeting?.title ?? "Meeting",
                    elapsed: meetingAssistant.elapsed,
                    listening: true
                )
            }
            guard let p = activeRunPreset else { return }
            switch phase {
            case .active:
                _ = timerEngine.recordTiming()
                TaktWidgetSyncService.syncSession(engine: timerEngine, preset: p, sessionActive: true)
            case .inactive, .background:
                TaktWidgetSyncService.syncSession(engine: timerEngine, preset: p, sessionActive: true)
            @unknown default:
                break
            }
        }
    }

    /// Icon sync + shortcuts + widget state — runs after the launch overlay is gone so cold start matches the first frame users see.
    private func runPostSplashForegroundWork() {
        TaktAppIconSync.applyCurrentPalette()
        processPendingShortcutIntent()
        if let p = activeRunPreset {
            TaktWidgetSyncService.syncSession(
                engine: timerEngine,
                preset: p,
                sessionActive: true
            )
        } else {
            clearOrphanedLiveActivitiesIfIdle()
        }
    }

    /// A killed process cannot keep a talk. Drop any Island left from the previous launch.
    private func clearOrphanedLiveActivitiesIfIdle() {
        if activeRunPreset == nil {
            TaktWidgetSyncService.endSessionVisuals()
        }
        if !meetingAssistant.isListening {
            TaktWidgetSyncService.endMeetingVisuals()
        }
    }

    private func processPendingShortcutIntent() {
        guard let id = TaktPendingShortcut.consumePendingPresetId(),
              let preset = presetStore.presets.first(where: { $0.id == id }) else { return }
        beginRunIfAllowed(with: preset)
    }

    private func beginRunIfAllowed(with preset: Preset) {
        guard !preset.segments.isEmpty else { return }
        if meetingAssistant.isListening {
            meetingMicAlert = true
            return
        }
        if AppSettings.skipDNDPrompt {
            commitRun(with: preset)
        } else {
            pendingRunPreset = preset
            showDNDGate = true
        }
    }

    private func commitRun(with preset: Preset) {
        timerEngine.loadPreset(preset)
        activeRunPreset = preset
        presentedRunSession = preset
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func applyLiveSessionPause() {
        guard activeRunPreset != nil else { return }
        timerEngine.pause()
        HapticsService.sessionPausedOrResumed()
        NotificationCueScheduler().cancelAll()
        if let preset = activeRunPreset {
            TaktWidgetSyncService.syncSession(engine: timerEngine, preset: preset, sessionActive: true)
        }
    }

    private func applyLiveSessionResume() {
        guard activeRunPreset != nil else { return }
        timerEngine.resume()
        HapticsService.sessionPausedOrResumed()
        Task { await NotificationCueScheduler().reschedule(engine: timerEngine) }
        if let preset = activeRunPreset {
            TaktWidgetSyncService.syncSession(engine: timerEngine, preset: preset, sessionActive: true)
        }
    }

    private func consumePendingLiveSession() {
        guard let destination = TaktPendingLiveSession.consume() else { return }
        openLiveSession(from: destination.rawValue)
    }

    /// Island and Lock Screen taps land on the live talk or the listening meeting.
    private func openLiveSession(from raw: String?) {
        _ = TaktPendingLiveSession.consume()
        guard let raw, let destination = TaktLiveSessionDestination(rawValue: raw) else { return }
        switch destination {
        case .talk:
            guard let preset = activeRunPreset else { return }
            _ = timerEngine.recordTiming()
            presentedRunSession = preset
            TaktWidgetSyncService.syncSession(engine: timerEngine, preset: preset, sessionActive: true)
        case .meeting:
            selectedTab = 2
            if meetingAssistant.isListening {
                TaktWidgetSyncService.syncMeeting(
                    title: meetingAssistant.activeMeeting?.title ?? "Meeting",
                    elapsed: meetingAssistant.elapsed,
                    listening: true
                )
            }
        }
    }

    private func endRun() {
        rehearsalCoach.stopCoaching()
        microphoneGate.release(.coach)
        timerEngine.stop(resetToIdle: true)
        activeRunPreset = nil
        presentedRunSession = nil
        UIApplication.shared.isIdleTimerDisabled = meetingAssistant.isListening
        TaktWidgetSyncService.endSessionVisuals()
    }
}

/// Minimized-session UI: the only view (besides `RunSessionView`) that refreshes at 1 Hz.
/// Owns the mini-bar beat — ticks the engine while minimized and pushes widget state
/// (cheap no-op when nothing semantic changed, see `TaktWidgetSyncService`).
private struct MiniTimerOverlay: View {
    let preset: Preset
    let extraBottomLift: CGFloat
    let onOpen: () -> Void

    @EnvironmentObject private var timerEngine: TimerEngine
    /// Local 1 Hz invalidation for countdown labels; the engine intentionally does not
    /// publish per-second elapsed (see `TimerEngine.elapsedInCurrentSegment`).
    @State private var secondBeat = 0

    var body: some View {
        DraggableFloatingMiniBar(
            presetName: preset.name,
            remainingLabel: remainingLabel,
            segmentLabel: segmentLabel,
            ringPhase: TaktTheme.sessionRingPhase(engine: timerEngine, preset: preset),
            isPaused: timerEngine.runState == .paused,
            isCompleted: timerEngine.runState == .completed,
            isIdleEngine: timerEngine.runState == .idle,
            extraBottomLift: extraBottomLift,
            onOpen: onOpen
        )
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            secondBeat &+= 1
            _ = timerEngine.tick(now: now)
            sync()
        }
        .onChange(of: timerEngine.runState) { _, _ in sync() }
        .onChange(of: timerEngine.currentSegmentIndex) { _, _ in sync() }
    }

    private var remainingLabel: String {
        _ = secondBeat
        return timerEngine.recordedTiming?.segmentClock ?? TaktTimeDisplay.clock(timerEngine.remainingInSegment)
    }

    private var segmentLabel: String {
        let idx = timerEngine.currentSegmentIndex + 1
        let total = max(timerEngine.segments.count, 1)
        return "Segment \(idx) of \(total)"
    }

    private func sync() {
        TaktWidgetSyncService.syncSession(engine: timerEngine, preset: preset, sessionActive: true)
    }
}

/// Starts a meeting Live Activity so the closed Island shows the Takt mark while recording.
private struct TaktMeetingLiveActivitySync: View {
    @ObservedObject var assistant: TaktMeetingAssistant
    var accentPaletteRaw: String

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear { sync() }
            .onChange(of: assistant.isListening) { _, _ in sync() }
            .onChange(of: assistant.elapsed) { _, _ in
                guard assistant.isListening else { return }
                sync()
            }
            .onChange(of: assistant.activeMeeting?.title) { _, _ in sync() }
            .onChange(of: accentPaletteRaw) { _, _ in sync() }
    }

    private func sync() {
        let title = assistant.activeMeeting?.title ?? "Meeting"
        TaktWidgetSyncService.syncMeeting(
            title: title,
            elapsed: assistant.elapsed,
            listening: assistant.isListening
        )
    }
}

#Preview {
    let meetingStore = TaktMeetingStore()
    let meetingAssistant = TaktMeetingAssistant(store: meetingStore)
    let engine = TimerEngine()
    let gate = TaktMicrophoneGate()
    let coach = TaktRehearsalCoach(engine: engine, transcriber: TaktSpeechEngines.makeDefault(), announcer: TaktVoiceCoachAnnouncer())
    ContentView(timerEngine: engine, meetingAssistant: meetingAssistant, rehearsalCoach: coach, microphoneGate: gate)
        .environmentObject(PresetStore())
        .environmentObject(engine)
        .environmentObject(SessionStats())
        .environmentObject(meetingStore)
        .environmentObject(meetingAssistant)
        .environmentObject(gate)
        .environmentObject(coach)
        .preferredColorScheme(.dark)
}
