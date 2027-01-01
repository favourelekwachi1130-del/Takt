import ActivityKit
import SwiftUI
import UIKit

struct TaktSettingsView: View {
    var showsDoneButton = false

    @AppStorage("taktAppearance") private var appearanceRaw = "dark"
    @AppStorage(TaktUserSettings.accentPaletteKey) private var accentPaletteRaw = TaktAccentPalette.tangerine.rawValue
    @AppStorage(TaktUserSettings.miniBarExtraBottomKey) private var miniBarExtraBottom = 12.0
    @AppStorage(TaktUserSettings.rehearsalModeKey) private var rehearsalMode = false
    @AppStorage(TaktUserSettings.coachEnabledKey) private var coachEnabled = false
    @AppStorage(TaktUserSettings.startCountdownRitualKey) private var countdownBeforeStart = true
    @AppStorage("askAboutFocusBeforeTalk") private var askAboutFocusBeforeTalk = false
    @AppStorage(TaktUserSettings.speechEngineKey) private var speechEngineRaw = TaktSpeechEngineKind.automatic.rawValue

    @AppStorage(TaktUserSettings.hapticIntensityKey) private var hapticRaw = TaktUserSettings.HapticIntensity.medium.rawValue
    @AppStorage(TaktUserSettings.cueSoundsEnabledKey) private var cueSounds = false
    @AppStorage(TaktUserSettings.backgroundNotificationsEnabledKey) private var bgNotifications = true

    @AppStorage(TaktUserSettings.firstCueFractionKey) private var storedFirstCueFraction = 0.75
    @AppStorage(TaktUserSettings.secondCueFractionKey) private var storedSecondCueFraction = 0.9

    @Environment(\.dismiss) private var dismiss
    @State private var iCloudStatusLabel = "…"
    @ObservedObject private var cloudSync = TaktMeetingCloudSync.shared
    @EnvironmentObject private var meetingStore: TaktMeetingStore
    @State private var cloudSyncToggle = UserDefaults.standard.bool(forKey: TaktUserSettings.cloudSyncEnabledKey)

    @available(iOS 16.2, *)
    private var liveActivityAuthorizationRow: some View {
        let ok = ActivityAuthorizationInfo().areActivitiesEnabled
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
                .imageScale(.large)
            VStack(alignment: .leading, spacing: 4) {
                Text(ok ? "Live Activities allowed for Takt" : "Live Activities are off")
                    .font(.subheadline.weight(.semibold))
                if !ok {
                    Text("Turn on: Settings → Takt → Live Activities (allow updates).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hapticBinding: Binding<TaktUserSettings.HapticIntensity> {
        Binding(
            get: { TaktUserSettings.HapticIntensity(rawValue: hapticRaw) ?? .medium },
            set: { hapticRaw = $0.rawValue }
        )
    }

    private var firstCueBinding: Binding<Double> {
        Binding(
            get: { storedFirstCueFraction },
            set: { newVal in
                var f = TaktUserSettings.clampFirstCueFraction(newVal)
                let maxFirstAllowed = storedSecondCueFraction - TaktUserSettings.minimumCueGapFraction
                if f > maxFirstAllowed {
                    f = max(TaktUserSettings.cueTimingMinFraction, maxFirstAllowed)
                }
                storedFirstCueFraction = f
                let minSecond = f + TaktUserSettings.minimumCueGapFraction
                if storedSecondCueFraction < minSecond {
                    storedSecondCueFraction = min(TaktUserSettings.cueTimingMaxFraction, minSecond)
                }
            }
        )
    }

    private var speechEngineBinding: Binding<TaktSpeechEngineKind> {
        Binding(
            get: { (TaktSpeechEngineKind(rawValue: speechEngineRaw) ?? .automatic).pickerValue },
            set: { speechEngineRaw = $0.pickerValue.rawValue }
        )
    }

    private var accentPaletteBinding: Binding<TaktAccentPalette> {
        Binding(
            get: { TaktAccentPalette(rawValue: accentPaletteRaw) ?? .tangerine },
            set: { accentPaletteRaw = $0.rawValue }
        )
    }

    private var secondCueBinding: Binding<Double> {
        Binding(
            get: { storedSecondCueFraction },
            set: { newVal in
                var s = TaktUserSettings.clampSecondCueFraction(first: storedFirstCueFraction, proposed: newVal)
                let minSecond = storedFirstCueFraction + TaktUserSettings.minimumCueGapFraction
                if s < minSecond {
                    s = min(TaktUserSettings.cueTimingMaxFraction, minSecond)
                }
                storedSecondCueFraction = s
                let maxFirst = s - TaktUserSettings.minimumCueGapFraction
                if storedFirstCueFraction > maxFirst {
                    storedFirstCueFraction = max(TaktUserSettings.cueTimingMinFraction, maxFirst)
                }
            }
        )
    }

    private func cuePercentLabel(_ fraction: Double) -> String {
        "\(Int(round(fraction * 100)))% through each segment"
    }

    /// Quiet installed-build identity: marketing version and CFBundleVersion.
    private var appBuildLabel: String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let build = (info?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if version.isEmpty, build.isEmpty {
            return "Takt"
        }
        if version.isEmpty {
            return "Takt (\(build))"
        }
        if build.isEmpty {
            return "Takt \(version)"
        }
        return "Takt \(version) (\(build))"
    }

    private var speechEngineStatusLabel: String {
        let availability = TaktSpeechEngineAvailability.current()
        let preference = (TaktSpeechEngineKind(rawValue: speechEngineRaw) ?? .automatic).pickerValue
        if preference == .appleOnDevice {
            return availability.appleOnDeviceAvailable ? "Apple on-device" : "Unavailable"
        }
        if availability.whisperKitLinked || availability.fluidAudioLinked {
            return "Enhanced"
        }
        return availability.appleOnDeviceAvailable ? "Apple on-device" : "Unavailable"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Countdown before start", isOn: $countdownBeforeStart)
                        .tint(TaktTheme.accent)
                    Toggle("Rehearsal timing in recap", isOn: $rehearsalMode)
                        .tint(TaktTheme.accent)
                    Toggle("Vocal coach by default", isOn: $coachEnabled)
                        .tint(TaktTheme.accent)
                    Toggle("Ask about Focus before a talk", isOn: $askAboutFocusBeforeTalk)
                        .tint(TaktTheme.accent)
                } header: {
                    Text("Timer session")
                } footer: {
                    Text("These apply when a talk starts.")
                }

                Section {
                    Picker("Listening engine", selection: speechEngineBinding) {
                        ForEach(TaktSpeechEngineKind.pickerCases) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }
                    .tint(TaktTheme.accent)
                    LabeledContent("On this iPhone", value: speechEngineStatusLabel)
                } header: {
                    Text("Listening")
                } footer: {
                    Text(speechEngineBinding.wrappedValue.settingsFooter)
                }

                Section {
                    LabeledContent("Lift above tab bar") {
                        Text("\(Int(miniBarExtraBottom)) pt")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $miniBarExtraBottom, in: 0...28, step: 2)
                        .tint(TaktTheme.accent)
                        .accessibilityLabel("Lift above tab bar")
                        .accessibilityValue("\(Int(miniBarExtraBottom)) points")
                } header: {
                    Text("Mini timer bar")
                } footer: {
                    Text("Drag the minimized timer to the top or bottom edge. Tap it to open the talk.")
                }

                Section {
                    LabeledContent("iCloud sync", value: iCloudStatusLabel)
                } footer: {
                    Text("Plans sync to your private iCloud. Talk counts stay on this iPhone.")
                }

                Section {
                    Toggle("Cloud meeting sync", isOn: $cloudSyncToggle)
                        .tint(TaktTheme.accent)
                        .onChange(of: cloudSyncToggle) { _, enabled in
                            Task { await cloudSync.setEnabled(enabled, store: meetingStore) }
                        }
                    LabeledContent("Cloud status", value: cloudSync.statusLabel)
                    if let lastError = cloudSync.lastError {
                        Text(lastError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Meetings")
                } footer: {
                    Text("Meetings stay on this iPhone unless you turn this on. Cloud sync uses Sign in with Apple. There is no Takt password. Turning it off stops new uploads.")
                }

                Section {
                    Picker("Accent color", selection: accentPaletteBinding) {
                        ForEach(TaktAccentPalette.allCases) { palette in
                            Text(palette.displayName).tag(palette)
                        }
                    }
                    .tint(TaktTheme.accent)

                    Picker("Appearance", selection: $appearanceRaw) {
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                        Text("System").tag("system")
                    }
                    .tint(TaktTheme.accent)
                } header: {
                    Text("Look")
                } footer: {
                    Text("Accent colors the tabs, buttons, and timer ring.")
                }

                Section {
                    LabeledContent("First cue", value: cuePercentLabel(storedFirstCueFraction))
                    Slider(
                        value: firstCueBinding,
                        in: TaktUserSettings.cueTimingMinFraction ... TaktUserSettings.cueTimingMaxFraction,
                        step: 0.01
                    )
                    .tint(TaktTheme.accent)
                    .accessibilityLabel("First cue")
                    .accessibilityValue(cuePercentLabel(storedFirstCueFraction))
                    LabeledContent("Second cue", value: cuePercentLabel(storedSecondCueFraction))
                    Slider(
                        value: secondCueBinding,
                        in: TaktUserSettings.cueTimingMinFraction ... TaktUserSettings.cueTimingMaxFraction,
                        step: 0.01
                    )
                    .tint(TaktTheme.accent)
                    .accessibilityLabel("Second cue")
                    .accessibilityValue(cuePercentLabel(storedSecondCueFraction))
                } header: {
                    Text("Cue timing")
                } footer: {
                    Text("The second cue stays after the first. These times apply to every plan.")
                }

                Section {
                    Picker("Haptic intensity", selection: hapticBinding) {
                        ForEach(TaktUserSettings.HapticIntensity.allCases, id: \.self) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .tint(TaktTheme.accent)

                    Button("Preview First Cue") {
                        HapticsService.playFirstCue()
                    }
                    Button("Preview Second Cue") {
                        HapticsService.playSecondCue()
                    }
                    Button("Preview Segment End") {
                        HapticsService.playSegmentEnd()
                    }
                } header: {
                    Text("Cues")
                } footer: {
                    Text("Preview plays the cue at the intensity above.")
                }

                Section {
                    Toggle("Cue sounds", isOn: $cueSounds)
                        .tint(TaktTheme.accent)
                } footer: {
                    Text("Short taps when a cue fires.")
                }

                Section {
                    Toggle("Background notifications", isOn: $bgNotifications)
                        .tint(TaktTheme.accent)
                } footer: {
                    Text("Alerts the next cue while Takt is in the background.")
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open Settings", systemImage: "gearshape")
                    }
                } header: {
                    Text("Focus & notifications")
                } footer: {
                    Text("Focus and notifications are controlled in iPhone Settings.")
                }

                if #available(iOS 16.2, *) {
                    Section {
                        liveActivityAuthorizationRow
                    } header: {
                        Text("Lock Screen & Dynamic Island")
                    } footer: {
                        Text("The live timer uses a Live Activity on the Lock Screen and Dynamic Island.")
                    }
                }

                Section {
                    Text("On-device listening uses open-source speech packages and model weights. Required license notices are in the app bundle. WhisperKit is MIT-licensed. FluidAudio is Apache-2.0. Parakeet Ultra weights are CC-BY-4.0 (NVIDIA / moondream / FluidInference). OpenAI Whisper weights are MIT. Meeting audio stays on this iPhone unless you turn on cloud meeting sync. First use may download model weights.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Legal")
                } footer: {
                    Text("Acknowledgements. Meeting turns use anonymous labels such as Speaker 1 until you type a name. Takt does not identify people from voice.")
                }

                Section {
                } footer: {
                    Text(appBuildLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .task {
                iCloudStatusLabel = await TaktICloudPresetsSync.iCloudStatusLabel()
                cloudSyncToggle = cloudSync.isEnabled
                await cloudSync.refreshStatus()
            }
            .onChange(of: cloudSync.statusLabel) { _, _ in
                cloudSyncToggle = cloudSync.isEnabled
            }
        }
    }
}

#Preview {
    TaktSettingsView()
        .environmentObject(TaktMeetingStore())
}
