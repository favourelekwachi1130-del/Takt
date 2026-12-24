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
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    TaktHeroBanner(displayName: displayName)

                    if hasActiveSession {
                        activeTalkCard
                    } else {
                        nextTalkCard
                    }

                    secondaryActions

                    footerStats
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .taktScreenBackground()
            .navigationTitle("Takt")
            .navigationBarTitleDisplayMode(.inline)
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
                            .font(.body.weight(.semibold))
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

    private var activeTalkCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(activeTalkStatus)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TaktTheme.accent)
            Text(timerEngine.currentSegment?.title ?? nextPreset?.name ?? "Live talk")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
            Text(activeTalkCaption)
                .font(.subheadline)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
            Button {
                openTimerFullScreen?()
            } label: {
                Text("Open timer")
            }
            .buttonStyle(TaktPrimaryButtonStyle())
        }
        .taktCardStyle()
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
    private var nextTalkCard: some View {
        if let preset = nextPreset {
            VStack(alignment: .leading, spacing: 14) {
                Text("Next talk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                Text(preset.name)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(planCaption(preset))
                    .font(.subheadline)
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                Button {
                    launchPresentation?(preset)
                } label: {
                    Text("Start")
                }
                .buttonStyle(TaktPrimaryButtonStyle())
                .disabled(preset.segments.isEmpty)
                Button("Edit plan") {
                    path.append(preset.id)
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
            }
            .taktCardStyle()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("No plans yet")
                    .font(.title2.weight(.semibold))
                Text("Create a talk with timed segments, then start when you are ready.")
                    .font(.subheadline)
                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                Button {
                    createNewPresentation()
                } label: {
                    Text("New presentation")
                }
                .buttonStyle(TaktPrimaryButtonStyle())
            }
            .taktCardStyle()
        }
    }

    private var secondaryActions: some View {
        VStack(spacing: 0) {
            if nextPreset != nil {
                secondaryRow(title: "New presentation", systemImage: "plus") {
                    createNewPresentation()
                }
                Divider().padding(.leading, 52)
            }
            secondaryRow(title: "Listen in a meeting", systemImage: "waveform") {
                selectTab?(2)
            }
            Divider().padding(.leading, 52)
            secondaryRow(title: "Draft a pitch", systemImage: "text.badge.plus") {
                showPitchBrief = true
            }
            Divider().padding(.leading, 52)
            secondaryRow(title: "All plans", systemImage: "list.bullet") {
                selectTab?(1)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                .fill(TaktTheme.cardBackground(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                .stroke(TaktTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous))
    }

    private func secondaryRow(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(TaktTheme.accent)
                    .frame(width: 28, height: 28)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(TaktTheme.iconNeutral(for: colorScheme))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footerStats: some View {
        Button {
            statSheet = .completed
        } label: {
            Text(footerCopy)
                .font(.footnote)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(footerCopy)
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
