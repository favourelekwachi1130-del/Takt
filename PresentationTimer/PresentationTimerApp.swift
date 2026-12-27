import SwiftUI

@main
struct PresentationTimerApp: App {
    @StateObject private var presetStore = PresetStore()
    @StateObject private var timerEngine: TimerEngine
    @StateObject private var sessionStats = SessionStats()
    @StateObject private var meetingStore: TaktMeetingStore
    @StateObject private var meetingAssistant: TaktMeetingAssistant
    @StateObject private var microphoneGate: TaktMicrophoneGate
    @StateObject private var rehearsalCoach: TaktRehearsalCoach
    @State private var showLaunchSplash = true

    init() {
        let engine = TimerEngine()
        let store = TaktMeetingStore()
        let gate = TaktMicrophoneGate()
        _timerEngine = StateObject(wrappedValue: engine)
        _meetingStore = StateObject(wrappedValue: store)
        _microphoneGate = StateObject(wrappedValue: gate)
        _meetingAssistant = StateObject(
            wrappedValue: TaktMeetingAssistant(
                store: store,
                interpreterSlot: TaktMeetingInterpreterSlot(child: TaktOfficeMeetingInterpreter()),
                microphoneGate: gate
            )
        )
        let coach = TaktRehearsalCoach(
            engine: engine,
            transcriber: TaktSpeechEngines.makeDefault(),
            announcer: TaktVoiceCoachAnnouncer()
        )
        coach.onStopped = { [weak gate] in
            gate?.release(.coach)
        }
        _rehearsalCoach = StateObject(wrappedValue: coach)
        TaktLiveSessionCommand.startObserving()
        Task { await TaktOfficeModel.shared.prepare() }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView(
                    timerEngine: timerEngine,
                    meetingAssistant: meetingAssistant,
                    rehearsalCoach: rehearsalCoach,
                    microphoneGate: microphoneGate
                )
                    .environmentObject(presetStore)
                    .environmentObject(timerEngine)
                    .environmentObject(sessionStats)
                    .environmentObject(meetingStore)
                    .environmentObject(meetingAssistant)
                    .environmentObject(microphoneGate)
                    .environmentObject(rehearsalCoach)
                    .environment(\.taktLaunchSplashDismissed, !showLaunchSplash)
                    .onOpenURL { url in
                        Self.handleIncomingURL(url, presetStore: presetStore)
                    }
                    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                        guard let url = activity.webpageURL else { return }
                        Self.handleIncomingURL(url, presetStore: presetStore)
                    }

                if showLaunchSplash {
                    TaktLaunchSplashView {
                        withAnimation(.easeInOut(duration: 0.48)) {
                            showLaunchSplash = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
        }
    }

    /// Live Activity taps (`takt://live/talk`, `takt://live/meeting`) and preset import links.
    private static func handleIncomingURL(_ url: URL, presetStore: PresetStore) {
        if let destination = TaktLiveSessionURL.destination(from: url) {
            TaktPendingLiveSession.set(destination)
            NotificationCenter.default.post(name: .taktOpenLiveSession, object: destination.rawValue)
            return
        }
        handleIncomingPresetURL(url, presetStore: presetStore)
    }

    /// Universal Links (`https://takt-it.com/import?p=…`) and custom scheme (`takt://import?p=…`).
    private static func handleIncomingPresetURL(_ url: URL, presetStore: PresetStore) {
        guard let imported = try? TaktPresetURL.importPreset(from: url) else { return }
        presetStore.upsert(imported)
    }
}
