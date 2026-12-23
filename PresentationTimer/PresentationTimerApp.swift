import SwiftUI

@main
struct PresentationTimerApp: App {
    @StateObject private var presetStore = PresetStore()
    @StateObject private var timerEngine = TimerEngine()
    @StateObject private var sessionStats = SessionStats()
    @StateObject private var meetingStore: TaktMeetingStore
    @StateObject private var meetingAssistant: TaktMeetingAssistant
    @State private var showLaunchSplash = true

    init() {
        let store = TaktMeetingStore()
        _meetingStore = StateObject(wrappedValue: store)
        _meetingAssistant = StateObject(wrappedValue: TaktMeetingAssistant(store: store))
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView(timerEngine: timerEngine, meetingAssistant: meetingAssistant)
                    .environmentObject(presetStore)
                    .environmentObject(timerEngine)
                    .environmentObject(sessionStats)
                    .environmentObject(meetingStore)
                    .environmentObject(meetingAssistant)
                    .environment(\.taktLaunchSplashDismissed, !showLaunchSplash)
                    .onOpenURL { url in
                        Self.handleIncomingPresetURL(url, presetStore: presetStore)
                    }
                    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                        guard let url = activity.webpageURL else { return }
                        Self.handleIncomingPresetURL(url, presetStore: presetStore)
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

    /// Universal Links (`https://takt-app.org/import?p=…`) and custom scheme (`takt://import?p=…`).
    private static func handleIncomingPresetURL(_ url: URL, presetStore: PresetStore) {
        guard let imported = try? TaktPresetURL.importPreset(from: url) else { return }
        presetStore.upsert(imported)
    }
}
