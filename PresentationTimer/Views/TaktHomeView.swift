import SwiftUI

/// Home: one next talk, one Start action, then quieter secondary paths.
struct TaktHomeView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @EnvironmentObject private var timerEngine: TimerEngine
    @EnvironmentObject private var sessionStats: SessionStats
    @Environment(\.taktLaunchPresentation) private var launchPresentation
    @Environment(\.taktOpenTimerFullScreen) private var openTimerFullScreen
    @Environment(\.taktSelectTab) private var selectTab
    @Environment(\.taktHasActiveSession) private var hasActiveSession
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("taktAppearance") private var appearanceRaw = "dark"
    @AppStorage(TaktUserSettings.displayNameKey) private var displayName = ""

    @State private var path = NavigationPath()
    @State private var statSheet: StatInfoSheet?
    @State private var showPitchBrief = false

    private var nextPreset: Preset? {
        presetStore.presets.first
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    TaktHeroBanner(displayName: displayName)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        .listRowBackground(Color.clear)
                }

                if hasActiveSession {
                    activeTalkSection
                } else {
                    nextTalkSection
                }

                Section {
                    if nextPreset != nil {
                        Button("New plan") {
                            createNewPresentation()
                        }
                    }
                    Button("Listen in a meeting") {
                        selectTab?(2)
                    }
                    Button("Draft a pitch") {
                        showPitchBrief = true
                    }
                    Button("All plans") {
                        selectTab?(1)
                    }
                }

                Section {
                    Button {
                        statSheet = .completed
                    } label: {
                        Text(footerCopy)
                            .font(.footnote)
                            .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .taktScreenBackground()
            .navigationTitle("Takt")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Appearance", selection: $appearanceRaw) {
                            Text("Dark").tag("dark")
                            Text("Light").tag("light")
                            Text("System").tag("system")
                        }
                    } label: {
                        Image(systemName: "circle.lefthalf.filled")
                    }
                    .accessibilityLabel("Appearance")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let preset = presetStore.presets.first(where: { $0.id == id }) {
                    PresetEditorView(preset: preset)
                } else {
                    Text("Missing plan")
                }
            }
            .sheet(item: $statSheet) { sheet in
                statInfoSheetContent(sheet)
            }
            .sheet(isPresented: $showPitchBrief) {
                TaktPitchBriefView { preset in
                    path.append(preset.id)
                }
            }
        }
    }

    private var activeTalkSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(activeTalkStatus)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TaktTheme.accent)
                Text(timerEngine.currentSegment?.title ?? nextPreset?.name ?? "Live talk")
                    .font(.title2.weight(.semibold))
                Text(activeTalkCaption)
                    .font(.subheadline)
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
            }
            .padding(.vertical, 4)

            Button {
                openTimerFullScreen?()
            } label: {
                Text("Open timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(TaktTheme.accent)
        }
    }

    private var activeTalkStatus: String {
        switch timerEngine.runState {
        case .paused: return "Paused"
        case .completed: return "Talk complete"
        default: return "Talk in progress"
        }
    }

    private var activeTalkCaption: String {
        if timerEngine.runState == .completed {
            return "Open the timer to save and close."
        }
        let remaining = TaktTimeDisplay.clock(timerEngine.remainingInSegment)
        let index = timerEngine.currentSegmentIndex + 1
        let total = max(timerEngine.segments.count, 1)
        return "\(remaining) left · segment \(index) of \(total)"
    }

    @ViewBuilder
    private var nextTalkSection: some View {
        if let preset = nextPreset {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(preset.name)
                        .font(.title2.weight(.semibold))
                    Text(planCaption(preset))
                        .font(.subheadline)
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                }
                .padding(.vertical, 4)

                Button {
                    launchPresentation?(preset)
                } label: {
                    Text("Start")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(TaktTheme.accent)
                .disabled(preset.segments.isEmpty)

                Button("Edit plan") {
                    path.append(preset.id)
                }
            } header: {
                Text("Next talk")
            }
        } else {
            Section {
                Text("Create a talk with timed segments, then start when you are ready.")
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                Button {
                    createNewPresentation()
                } label: {
                    Text("New plan")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(TaktTheme.accent)
            } header: {
                Text("No plans yet")
            }
        }
    }

    private var footerCopy: String {
        let talks = sessionStats.completedPresentations
        let plans = presetStore.presets.count
        let talkWord = talks == 1 ? "talk" : "talks"
        let planWord = plans == 1 ? "plan" : "plans"
        return "\(talks) \(talkWord) completed · \(plans) \(planWord)"
    }

    private func planCaption(_ preset: Preset) -> String {
        let count = preset.segments.count
        let word = count == 1 ? "segment" : "segments"
        let total = TaktTimeDisplay.elapsedClock(preset.segments.reduce(0) { $0 + $1.durationSeconds })
        return "\(count) \(word) · \(total)"
    }

    private func createNewPresentation() {
        let p = Preset(name: "New talk", segments: [Segment(title: "Opening", durationSeconds: 180)])
        presetStore.upsert(p)
        path.append(p.id)
    }

    private func statInfoSheetContent(_ sheet: StatInfoSheet) -> some View {
        NavigationStack {
            ScrollView {
                Text(sheet.bodyCopy)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .taktScreenBackground()
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { statSheet = nil }
                }
            }
        }
    }
}

private enum StatInfoSheet: String, Identifiable {
    case completed

    var id: String { rawValue }

    var title: String { "Completed" }

    var bodyCopy: String {
        "This count goes up each time you finish a talk and tap Done on the session recap. It is a simple tally of completed rehearsals or live runs. Nothing is sent off-device."
    }
}

#Preview {
    TaktHomeView()
        .environmentObject(PresetStore())
        .environmentObject(TimerEngine())
        .environmentObject(SessionStats())
}
