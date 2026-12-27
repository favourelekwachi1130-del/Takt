import SwiftUI

/// Talks: the next talk is the subject, Start is the one prominent action.
struct TaktHomeView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @EnvironmentObject private var timerEngine: TimerEngine
    @EnvironmentObject private var sessionStats: SessionStats
    @EnvironmentObject private var meetingStore: TaktMeetingStore
    @ObservedObject private var officeModel = TaktOfficeModel.shared
    @AppStorage(TaktUserSettings.displayNameKey) private var displayName = ""
    @Environment(\.taktLaunchPresentation) private var launchPresentation
    @Environment(\.taktOpenTimerFullScreen) private var openTimerFullScreen
    @Environment(\.taktSelectTab) private var selectTab
    @Environment(\.taktHasActiveSession) private var hasActiveSession
    @Environment(\.taktOpenSettings) private var openSettings

    @State private var path = NavigationPath()
    @State private var statSheet: StatInfoSheet?
    @State private var showPitchBrief = false
    @State private var secondBeat = 0
    @ScaledMetric(relativeTo: .largeTitle) private var liveFigureSize: CGFloat = 56

    private var nextPreset: Preset? {
        presetStore.presets.first
    }

    private var otherPresets: [Preset] {
        Array(presetStore.presets.dropFirst().prefix(3))
    }

    var body: some View {
        NavigationStack(path: $path) {
            TaktFoldSplit {
                talksList(includeSubject: true, includeActions: true, includeSupport: true)
            } primary: {
                talksList(includeSubject: true, includeActions: false, includeSupport: false)
            } secondary: {
                talksList(includeSubject: false, includeActions: true, includeSupport: true)
            }
            .navigationTitle("Talks")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") {
                        openSettings?()
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Plan", systemImage: "square.and.pencil") {
                        createNewPresentation()
                    }
                    .labelStyle(.iconOnly)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let preset = presetStore.presets.first(where: { $0.id == id }) {
                    PresetEditorView(preset: preset)
                } else {
                    ContentUnavailableView("Missing Plan", systemImage: "questionmark.folder", description: Text("This plan is no longer on this iPhone."))
                }
            }
            .sheet(item: $statSheet) { sheet in
                statInfoSheetContent(sheet)
            }
            .sheet(isPresented: $showPitchBrief) {
                TaktPitchBriefView()
            }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                if hasActiveSession {
                    secondBeat &+= 1
                }
            }
            .onAppear { refreshOfficeBriefing() }
            .onChange(of: displayName) { _, _ in refreshOfficeBriefing() }
            .onChange(of: meetingStore.meetings) { _, _ in refreshOfficeBriefing() }
            .onChange(of: presetStore.presets) { _, _ in refreshOfficeBriefing() }
        }
    }

    private func talksList(includeSubject: Bool, includeActions: Bool, includeSupport: Bool) -> some View {
        List {
            if includeSubject {
                if hasActiveSession {
                    activeTalkSection(includeAction: includeActions)
                } else {
                    nowSection
                    nextTalkSection(includeActions: includeActions)
                }
            } else if includeActions {
                if hasActiveSession {
                    activeTalkActionSection
                } else if let preset = nextPreset {
                    nextTalkActionSection(preset)
                }
            }

            if includeSupport {
                if !hasActiveSession, !otherPresets.isEmpty {
                    otherPlansSection
                }

                recentTalksSection
                assignedTasksSection

                Section {
                    Button("Listen in a Meeting") {
                        selectTab?(2)
                    }
                    Button("Upload a Presentation") {
                        showPitchBrief = true
                    }
                }

                Section {
                    Button {
                        statSheet = .completed
                    } label: {
                        Text(footerCopy)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func activeTalkSection(includeAction: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(activeTalkStatus)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(liveRemainingLabel)
                    .font(.system(size: liveFigureSize, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(.primary)
                Text(timerEngine.currentSegment?.title ?? nextPreset?.name ?? "Live talk")
                    .font(.title3.weight(.semibold))
                Text(activeTalkCaption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            if includeAction {
                openTimerButton
            }
        }
    }

    private var activeTalkActionSection: some View {
        Section {
            openTimerButton
        }
    }

    private var openTimerButton: some View {
        Button {
            openTimerFullScreen?()
        } label: {
            Text("Open Timer")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(TaktTheme.accent)
    }

    private var activeTalkStatus: String {
        switch timerEngine.runState {
        case .paused: return "Paused"
        case .completed: return "Talk complete"
        default: return "Talk in progress"
        }
    }

    private var liveRemainingLabel: String {
        _ = secondBeat
        if timerEngine.runState == .completed {
            return "0:00"
        }
        return timerEngine.recordedTiming?.segmentClock ?? TaktTimeDisplay.clock(timerEngine.remainingInSegment)
    }

    private var activeTalkCaption: String {
        if timerEngine.runState == .completed {
            return "Open the timer to save and close."
        }
        let index = timerEngine.currentSegmentIndex + 1
        let total = max(timerEngine.segments.count, 1)
        return "Segment \(index) of \(total)"
    }

    @ViewBuilder
    private func nowSection() -> some View {
        let briefing = officeModel.briefing
        Section("Now") {
            VStack(alignment: .leading, spacing: 6) {
                Text(briefing.headline)
                    .font(.headline)
                Text(briefing.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)

            if includeSubject, briefing.nextAction != .idle, briefing.nextAction != .startTalk {
                Button(briefing.nextAction.buttonTitle) {
                    perform(briefing.nextAction)
                }
            }

            if let prep = briefing.meetingPrep {
                Text(prep)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func perform(_ action: TaktOfficeNextAction) {
        switch action {
        case .resumeMeeting, .interpretMeeting, .openMeetings:
            selectTab?(2)
        case .setName:
            openSettings?()
        case .rehearse(let id):
            if let preset = presetStore.presets.first(where: { $0.id == id }) {
                TaktUserSettings.beginGeneratedPitchRehearsal()
                launchPresentation?(preset)
            }
        case .uploadPresentation:
            showPitchBrief = true
        case .startTalk:
            if let preset = nextPreset {
                launchPresentation?(preset)
            }
        case .idle:
            break
        }
    }

    @ViewBuilder
    private func nextTalkSection(includeActions: Bool) -> some View {
        if let preset = nextPreset {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(preset.name)
                        .font(.title2.weight(.semibold))
                    Text(TaktTimeDisplay.elapsedClock(preset.plannedDuration))
                        .font(.system(size: liveFigureSize, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(planCaption(preset))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)

                if includeActions {
                    startTalkButton(preset)
                    if !preset.segments.allSatisfy(\.talkingPoints.isEmpty) {
                        Button("Rehearse this pitch") {
                            TaktUserSettings.beginGeneratedPitchRehearsal()
                            launchPresentation?(preset)
                        }
                    }
                    Button("Edit Plan") {
                        path.append(preset.id)
                    }
                }
            } header: {
                Text("Next Talk")
            }
        } else {
            Section {
                ContentUnavailableView {
                    Label("No Talks Yet", systemImage: "timer")
                } description: {
                    Text("Start a one-minute talk, or make a plan with timed segments.")
                } actions: {
                    Button("Start One Minute") {
                        startFirstTalk()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(TaktTheme.accent)
                    Button("New Plan") {
                        createNewPresentation()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
    }

    private func nextTalkActionSection(_ preset: Preset) -> some View {
        Section {
            startTalkButton(preset)
            Button("Edit Plan") {
                path.append(preset.id)
            }
        }
    }

    private func startTalkButton(_ preset: Preset) -> some View {
        Button {
            launchPresentation?(preset)
        } label: {
            Text("Start")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(TaktTheme.accent)
        .disabled(preset.segments.isEmpty)
        .accessibilityHint("Starts this talk. Minimize to keep the clock on the Island.")
    }

    @ViewBuilder
    private var recentTalksSection: some View {
        let recaps = TaktLiveTalkStore.shared.recaps
        if !recaps.isEmpty {
            Section("Recent Talks") {
                ForEach(recaps.prefix(3)) { recap in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(recap.presetName)
                            .font(.headline)
                        Text(recapLine(recap))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func recapLine(_ recap: TaktTalkRecapRecord) -> String {
        let when = recap.finishedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(when) · \(TaktTimeDisplay.elapsedClock(recap.wallSeconds)) · planned \(TaktTimeDisplay.elapsedClock(recap.plannedSeconds))"
    }

    @ViewBuilder
    private var assignedTasksSection: some View {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tasks = officeModel.briefing.tasks
        Section("Your tasks") {
            if name.isEmpty {
                Text("Set your name in Settings. Takt then lists meeting tasks assigned to that name.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if tasks.isEmpty {
                Text("No meeting task is assigned to \(name) yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tasks.prefix(5)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.task.text)
                            .font(.subheadline)
                        Text(taskCaption(item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Open Meetings") {
                    selectTab?(2)
                }
            }
        }
    }

    private func taskCaption(_ item: TaktOfficeDueTask) -> String {
        if let due = item.duePhrase {
            return "\(item.task.meetingTitle) · due \(due)"
        }
        return "\(item.task.meetingTitle) · \(item.task.assignedBecause)"
    }

    private var otherPlansSection: some View {
        Section("Plans") {
            ForEach(otherPresets) { preset in
                NavigationLink(value: preset.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preset.name)
                        Text(planCaption(preset))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if presetStore.presets.count > 4 {
                Button("See All") {
                    selectTab?(1)
                }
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
        return "\(count) \(word)"
    }

    private func refreshOfficeBriefing() {
        officeModel.reindex(
            meetings: meetingStore.meetings,
            knowledge: meetingStore.knowledge,
            presets: presetStore.presets
        )
        officeModel.refresh(
            meetings: meetingStore.meetings,
            presets: presetStore.presets,
            recapNames: TaktLiveTalkStore.shared.recaps.map(\.presetName),
            yourName: displayName,
            unfinishedMeetingIDs: meetingStore.unfinishedMeetings.map(\.id)
        )
    }

    private func startFirstTalk() {
        let talk = Preset.sample
        presetStore.upsert(talk)
        launchPresentation?(talk)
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
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { statSheet = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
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
        .environmentObject(TaktMeetingStore())
}
