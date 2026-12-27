import SwiftUI
import UIKit

struct TaktMeetingsView: View {
    @EnvironmentObject private var store: TaktMeetingStore
    @EnvironmentObject private var assistant: TaktMeetingAssistant
    @AppStorage(TaktUserSettings.displayNameKey) private var displayName = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.taktOpenSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var recordingFigureSize: CGFloat = 44

    @State private var title = ""
    @State private var source: TaktListenSource = .iPhoneMicrophone
    @State private var consent = false
    @State private var selected: TaktMeetingRecord?
    @State private var editingCard: TaktKnowledgeCard?
    @State private var showNewKnowledge = false

    var body: some View {
        NavigationStack {
            TaktFoldSplit {
                meetingsList(includeListen: true, includeHistory: true)
            } primary: {
                if assistant.isCapturingMeeting || assistant.isFinishing {
                    meetingsList(includeListen: true, includeHistory: false, includeListenActions: false)
                } else {
                    meetingsList(includeListen: false, includeHistory: false, watchOnly: true)
                }
            } secondary: {
                if assistant.isCapturingMeeting || assistant.isFinishing {
                    meetingsList(includeListen: false, includeHistory: true, includeStop: true)
                } else {
                    meetingsList(includeListen: true, includeHistory: true)
                }
            }
            .navigationTitle("Meetings")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") {
                        openSettings?()
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Add Knowledge") {
                            showNewKnowledge = true
                        }
                        Button("Check Listener") {
                            assistant.checkListener()
                        }
                    } label: {
                        Label("Meeting Actions", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $selected) { meeting in
                TaktMeetingRecapView(meetingID: meeting.id)
            }
            .sheet(item: $editingCard) { card in
                TaktKnowledgeEditorView(card: card)
            }
            .sheet(isPresented: $showNewKnowledge) {
                TaktKnowledgeEditorView(card: nil)
            }
            .onAppear { assistant.refreshHardware() }
        }
    }

    private func meetingsList(
        includeListen: Bool,
        includeHistory: Bool,
        watchOnly: Bool = false,
        includeListenActions: Bool = true,
        includeStop: Bool = false
    ) -> some View {
        List {
            if includeListen {
                if includeListenActions {
                    recoverySection
                }
                listenSection(includeActions: includeListenActions)
            } else if includeStop {
                Section {
                    stopListeningButton
                }
            } else if watchOnly {
                Section("Listen") {
                    if let latest = store.meetings.first(where: { !$0.isUnfinished }) {
                        Text(latest.title)
                            .font(.title2.weight(.semibold))
                        Text(meetingLine(latest))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Listen")
                            .font(.title3.weight(.semibold))
                    }
                }
            }
            if includeHistory {
                assignedTasksSection
                if !store.knowledge.isEmpty {
                    knowledgeSection
                }
                meetingsSection
            }
        }
    }

    @ViewBuilder
    private var recoverySection: some View {
        let unfinished = store.unfinishedMeetings.filter { $0.id != assistant.activeMeeting?.id || !assistant.isCapturingMeeting }
        if !assistant.isCapturingMeeting, !assistant.isFinishing, !unfinished.isEmpty {
            Section("Unfinished recording") {
                ForEach(unfinished) { meeting in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(meeting.title)
                            .font(.headline)
                        Text(recoveryCopy(for: meeting))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let blocked = TaktListenResumePolicy.blockedMessage(for: assistant.resumeDecision),
                           assistant.activeMeeting?.id == meeting.id {
                            Text(blocked)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if assistant.isFinishing, let copy = assistant.stopPhase.progressCopy(fraction: assistant.stopProgressFraction) {
                            finishingProgress(copy)
                        }
                        Button("Resume Listening") {
                            assistant.resumeListening(meeting)
                            if assistant.isListening {
                                HapticsService.listenStarted()
                                TaktWidgetSyncService.syncMeeting(
                                    title: assistant.activeMeeting?.title ?? "Meeting",
                                    elapsed: assistant.elapsed,
                                    listening: true,
                                    startedAt: assistant.activeMeeting?.startedAt
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(assistant.isFinishing || (meeting.source == .magSafeListener && !assistant.hardware.connected))
                        HStack {
                            Button("Interpret") {
                                Task {
                                    selected = await assistant.interpretRecovered(meeting)
                                }
                            }
                            .disabled(assistant.isFinishing)
                            Button("Discard", role: .destructive) {
                                assistant.discardRecovered(meeting)
                            }
                            .disabled(assistant.isFinishing)
                        }
                    }
                }
            }
        }
    }

    private func listenSection(includeActions: Bool) -> some View {
        Section {
            if assistant.isCapturingMeeting || assistant.isFinishing {
                listeningCard(showsStop: includeActions)
            } else {
                startCard
            }
        } header: {
            Text("Listen")
        } footer: {
            if includeActions {
                Text("Audio stays on this iPhone. Start after the room knows you are listening. Stop and Interpret opens the recap.")
            }
        }
    }

    @ViewBuilder
    private var assignedTasksSection: some View {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tasks = TaktAssignedTaskFinder.tasks(in: store.meetings, yourName: name)
        Section("Your tasks") {
            if name.isEmpty {
                Text("Set your name in Settings. Tasks assigned to that name are listed from the meeting transcript.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if tasks.isEmpty {
                Text("No captured action is assigned to \(name).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(TaktOfficeReasoner.dueTasks(from: tasks)) { item in
                    Button {
                        selected = store.meetings.first { $0.id == item.task.meetingID }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.task.text)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Text(meetingTaskCaption(item))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item.task.assignedBecause)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func meetingTaskCaption(_ item: TaktOfficeDueTask) -> String {
        if let due = item.duePhrase {
            return "\(item.task.meetingTitle) · due \(due)"
        }
        return "\(item.task.meetingTitle) · \(item.task.sourceLabel)"
    }

    private var knowledgeSection: some View {
        Section("Knowledge") {
            if store.knowledge.isEmpty {
                Text("Decisions, people, projects, and standing notes show up here and are used the next time you listen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.sortedKnowledge) { card in
                    Button {
                        editingCard = card
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(card.kind.displayName) · \(card.topic)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                            Text(card.note)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Text("Seen \(card.hitCount) time\(card.hitCount == 1 ? "" : "s")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    let cards = store.sortedKnowledge
                    for index in offsets {
                        store.deleteKnowledge(id: cards[index].id)
                    }
                }
            }
        }
    }

    private var meetingsSection: some View {
        Section("Meetings") {
            if store.meetings.filter({ !$0.isUnfinished }).isEmpty {
                ContentUnavailableView("No Meetings Yet", systemImage: "waveform", description: Text("Listen when the room knows. Stop and Interpret opens the recap."))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(store.meetings.filter { !$0.isUnfinished }) { meeting in
                    Button {
                        selected = meeting
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(meeting.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(meetingLine(meeting))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    let finished = store.meetings.filter { !$0.isUnfinished }
                    for index in offsets {
                        store.deleteMeeting(id: finished[index].id)
                    }
                }
            }
        }
    }

    private var startCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Meeting", text: $title)
            Picker("Listen with", selection: $source) {
                ForEach(TaktListenSource.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
            hardwareStatus
            if let check = assistant.listenerCheckMessage {
                Text(check)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Everyone in the room has been told this is being recorded", isOn: $consent)
            Button {
                assistant.startListening(title: title, source: source, consentGranted: consent)
                if assistant.isListening {
                    HapticsService.listenStarted()
                    TaktWidgetSyncService.syncMeeting(
                        title: assistant.activeMeeting?.title ?? "Meeting",
                        elapsed: assistant.elapsed,
                        listening: true,
                        startedAt: assistant.activeMeeting?.startedAt
                    )
                }
            } label: {
                Label("Start Listening", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(TaktTheme.accent)
            .disabled(!consent || assistant.isFinishing || (source == .magSafeListener && !assistant.hardware.connected))
            if let error = assistant.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var listeningHeadline: String {
        if assistant.isFinishing { return "Finishing" }
        if assistant.isPausedForInterruption { return "Paused" }
        if assistant.listenStatus == "Preparing listening…" { return "Preparing" }
        return "Listening"
    }

    private var listeningPlaceholder: String {
        if assistant.isFinishing { return "Finishing the transcript…" }
        if let status = assistant.listenStatus, !status.isEmpty {
            return status
        }
        return "Waiting for speech…"
    }

    private func capturedSoundSummary(_ events: [TaktCapturedSound]) -> String {
        let names = events.suffix(4).map(\.kind.displayName)
        return names.joined(separator: " · ")
    }

    private func recoveryCopy(for meeting: TaktMeetingRecord) -> String {
        if meeting.lines.isEmpty {
            return "The recording so far is saved. Resume listening, interpret it, or discard it."
        }
        let count = meeting.lines.count
        let lineWord = count == 1 ? "line" : "lines"
        return "\(count) \(lineWord) were saved. Resume listening to keep this meeting, or interpret it."
    }

    private func listeningCard(showsStop: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                TaktListeningMark()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(listeningHeadline)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(assistant.activeMeeting?.title ?? "Meeting")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Text(TaktTimeDisplay.elapsedClock(assistant.elapsed))
                .font(.system(size: recordingFigureSize, weight: .semibold))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityLabel("Elapsed \(TaktTimeDisplay.elapsedClock(assistant.elapsed))")
                .accessibilityAddTraits(.updatesFrequently)
            Text(assistant.activeMeeting?.source.displayName ?? "Listening")
                .font(.caption)
                .foregroundStyle(.secondary)
            hardwareStatus
            if let check = assistant.listenerCheckMessage {
                Text(check)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice = assistant.soundNotice {
                Label(notice, systemImage: assistant.voiceActive ? "waveform" : "ear")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if let status = assistant.listenStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !assistant.capturedSounds.isEmpty {
                Text(capturedSoundSummary(assistant.capturedSounds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = assistant.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if assistant.liveLines.isEmpty && assistant.partialText.isEmpty {
                Text(listeningPlaceholder)
                    .foregroundStyle(.secondary)
            } else {
                TaktMeetingChatTranscript(
                    lines: assistant.liveLines,
                    partialText: assistant.isFinishing ? "" : assistant.partialText,
                    partialLanguage: assistant.partialLanguage,
                    speakerSense: assistant.speakerSense,
                    editableSpeakers: true,
                    onRename: { speakerIndex, name in
                        assistant.renameLiveSpeaker(speakerIndex: speakerIndex, to: name)
                    }
                )
            }
            if assistant.isFinishing {
                finishingProgress(assistant.stopPhase.progressCopy(fraction: assistant.stopProgressFraction) ?? "Finishing the transcript…")
            }
            if showsStop {
                stopListeningButton
            }
        }
    }

    private var stopListeningButton: some View {
        Button {
            HapticsService.listenStopped()
            Task {
                if let finished = await assistant.stopAndInterpret() {
                    selected = finished
                    consent = false
                }
            }
        } label: {
            Text(assistant.isFinishing ? "Finishing…" : "Stop and Interpret")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(TaktTheme.accent)
        .disabled(assistant.isFinishing)
        .accessibilityHint("Stops listening, finishes the transcript, and opens the recap.")
    }

    private func finishingProgress(_ copy: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ProgressView()
            Text(copy)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(copy)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private var hardwareStatus: some View {
        if assistant.hardware.connected {
            Text("MagSafe listener connected\(assistant.hardware.inputName.map { ": \($0)" } ?? "").")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if source == .magSafeListener {
            Text("MagSafe listener is not connected. Attach the Takt listener, or switch to the iPhone microphone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Same three-bar mark as the Dynamic Island, following Light/Dark and the current accent.
    private struct TaktListeningMark: View {
        var body: some View {
            ZStack {
                Image("TaktMarkBars")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                Image("TaktMarkAccent")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(TaktTheme.accent)
            }
            .frame(width: 28, height: 28)
        }
    }

    private func meetingLine(_ meeting: TaktMeetingRecord) -> String {
        let duration: String
        if let ended = meeting.endedAt {
            duration = TaktTimeDisplay.elapsedClock(ended.timeIntervalSince(meeting.startedAt))
        } else {
            duration = "In progress"
        }
        let consent = meeting.consentGrantedAt == nil ? "Consent not stored" : "Consent recorded"
        return "\(meeting.source.displayName) · \(duration) · \(consent)"
    }
}

struct TaktMeetingRecapView: View {
    let meetingID: UUID
    @EnvironmentObject private var store: TaktMeetingStore
    @EnvironmentObject private var assistant: TaktMeetingAssistant
    @AppStorage(TaktUserSettings.displayNameKey) private var displayName = ""
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = TaktMeetingAudioPlayer()
    @State private var draft: TaktMeetingRecord?
    @State private var editingNote: NoteEdit?

    private struct NoteEdit: Identifiable {
        var id: UUID
        var bucket: Bucket
        var text: String
        enum Bucket { case decision, action, question }
    }

    var body: some View {
        NavigationStack {
            List {
                if let meeting = draft {
                    interpretationSection(meeting)
                    followUpSection(meeting)
                    transcriptSection(meeting)
                    soundsSection(meeting)
                    citedNotes(meeting)
                    noteSection("Remembered from earlier meetings", meeting.interpretation?.remembered ?? [])
                    audioSection(meeting)
                } else {
                    ContentUnavailableView(
                        "Meeting unavailable",
                        systemImage: "waveform",
                        description: Text("This meeting is no longer on this iPhone.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .navigationTitle(draft?.title ?? "Meeting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        persist()
                        dismiss()
                    }
                    .disabled(assistant.isFinishing)
                }
            }
            .onAppear {
                draft = store.meetings.first(where: { $0.id == meetingID })
            }
            .onChange(of: store.meetings) { _, meetings in
                if let updated = meetings.first(where: { $0.id == meetingID }) {
                    draft = updated
                }
            }
            .onDisappear {
                player.stop()
                persist()
            }
            .sheet(item: $editingNote) { edit in
                NavigationStack {
                    Form {
                        TextField("Note", text: Binding(
                            get: { editingNote?.text ?? "" },
                            set: { editingNote?.text = $0 }
                        ), axis: .vertical)
                    }
                    .navigationTitle("Edit Note")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", systemImage: "xmark") { editingNote = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save", systemImage: "checkmark") { applyEdit() }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func interpretationSection(_ meeting: TaktMeetingRecord) -> some View {
        Section {
            if assistant.isFinishing {
                HStack(alignment: .center, spacing: 10) {
                    ProgressView()
                    Text(assistant.stopPhase.progressCopy(fraction: assistant.stopProgressFraction) ?? "Interpreting what was said…")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if let summary = meeting.interpretation?.summary.trimmingCharacters(in: .whitespacesAndNewlines),
                      !summary.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(summaryParagraphs(summary).enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textSelection(.enabled)
            } else {
                Text("Interpretation is missing. Interpret again from the stored transcript.")
                    .foregroundStyle(.secondary)
            }
            if meeting.consentGrantedAt != nil {
                Text("Consent recorded when listening started.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let warning = assistant.lastStopWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = assistant.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if needsRetry(meeting) {
                Button("Interpret Again") {
                    Task {
                        persist()
                        draft = await assistant.retryInterpretation(meeting)
                    }
                }
                .disabled(assistant.isFinishing)
            }
        } header: {
            Text("Interpretation")
        } footer: {
            Text("On-device interpretation from the words that were spoken. Cited lines stay verbatim. Audio stays on this iPhone.")
        }
    }

    @ViewBuilder
    private func followUpSection(_ meeting: TaktMeetingRecord) -> some View {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let followUp = TaktOfficeReasoner.followUp(for: meeting, yourName: name) {
            Section("Follow-up") {
                Text(followUp)
                    .font(.body)
                    .textSelection(.enabled)
                if let prep = TaktOfficeReasoner.meetingPrep(from: meeting, yourName: name) {
                    Text(prep)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func summaryParagraphs(_ summary: String) -> [String] {
        summary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func needsRetry(_ meeting: TaktMeetingRecord) -> Bool {
        if assistant.isFinishing { return false }
        if meeting.interpretation == nil { return true }
        let summary = meeting.interpretation?.summary.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if summary.isEmpty { return true }
        if assistant.lastStopWarning != nil { return true }
        if meeting.lines.isEmpty { return true }
        return false
    }

    @ViewBuilder
    private func citedNotes(_ meeting: TaktMeetingRecord) -> some View {
        let decisions = meeting.interpretation?.decisions ?? []
        let actions = meeting.interpretation?.actions ?? []
        let questions = meeting.interpretation?.openQuestions ?? []
        if meeting.interpretation != nil, decisions.isEmpty, actions.isEmpty, questions.isEmpty {
            Section("Cited notes") {
                Text("No decision, action, or question was cited from the transcript.")
                    .foregroundStyle(.secondary)
            }
        } else {
            editableNotes("Decisions", decisions, bucket: .decision)
            editableNotes("Actions", actions, bucket: .action)
            editableNotes("Open questions", questions, bucket: .question)
        }
    }

    @ViewBuilder
    private func soundsSection(_ meeting: TaktMeetingRecord) -> some View {
        let events = meeting.soundEvents ?? []
        if !events.isEmpty {
            Section("Sounds") {
                ForEach(events) { event in
                    HStack {
                        Text(event.kind.displayName)
                        Spacer()
                        Text(TaktTimeDisplay.elapsedClock(event.startedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(event.kind.displayName) at \(TaktTimeDisplay.elapsedClock(event.startedAt))")
                }
            }
        }
    }

    @ViewBuilder
    private func audioSection(_ meeting: TaktMeetingRecord) -> some View {
        if let url = store.audioURL(for: meeting) {
            Section("Recording") {
                Button(player.isPlaying ? "Stop audio" : "Play audio") {
                    if player.isPlaying {
                        player.stop()
                    } else {
                        player.play(url: url)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func editableNotes(_ title: String, _ notes: [TaktCitedNote], bucket: NoteEdit.Bucket) -> some View {
        if !notes.isEmpty {
            Section(title) {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(note.text)
                        Text(note.sourceLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            Button("Confirm") {
                                confirm(note.id, bucket: bucket)
                            }
                            .buttonStyle(.borderless)
                            Button("Edit") {
                                editingNote = NoteEdit(id: note.id, bucket: bucket, text: note.text)
                            }
                            .buttonStyle(.borderless)
                            Button("Drop", role: .destructive) {
                                drop(note.id, bucket: bucket)
                            }
                            .buttonStyle(.borderless)
                        }
                        .font(.subheadline)
                    }
                    .swipeActions {
                        Button("Confirm") {
                            confirm(note.id, bucket: bucket)
                        }
                        Button("Edit") {
                            editingNote = NoteEdit(id: note.id, bucket: bucket, text: note.text)
                        }
                        Button("Drop", role: .destructive) {
                            drop(note.id, bucket: bucket)
                        }
                    }
                    .contextMenu {
                        Button("Confirm") { confirm(note.id, bucket: bucket) }
                        Button("Edit") {
                            editingNote = NoteEdit(id: note.id, bucket: bucket, text: note.text)
                        }
                        Button("Drop", role: .destructive) { drop(note.id, bucket: bucket) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func noteSection(_ title: String, _ notes: [TaktCitedNote]) -> some View {
        if !notes.isEmpty {
            Section(title) {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.text)
                        Text(note.sourceLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func transcriptSection(_ meeting: TaktMeetingRecord) -> some View {
        Section {
            if meeting.lines.isEmpty {
                Text(assistant.lastStopWarning ?? "Nothing was captured.")
                    .foregroundStyle(.secondary)
                if needsRetry(meeting) {
                    Button("Interpret Again") {
                        Task {
                            persist()
                            draft = await assistant.retryInterpretation(meeting)
                        }
                    }
                    .disabled(assistant.isFinishing)
                }
            } else {
                TaktMeetingChatTranscript(
                    lines: meeting.lines,
                    partialText: "",
                    speakerSense: meeting.speakerSense ?? .pause,
                    editableSpeakers: true,
                    onRename: { speakerIndex, name in
                        renameSpeaker(speakerIndex: speakerIndex, name: name)
                    },
                    onCorrect: { lineID, text in
                        Task {
                            if let updated = await assistant.correctLine(
                                meetingID: meeting.id,
                                lineID: lineID,
                                text: text
                            ) {
                                draft = updated
                            }
                        }
                    }
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        } header: {
            Text("Transcript")
        } footer: {
            Text(transcriptFooter(meeting.speakerSense ?? .pause))
        }
    }

    private func transcriptFooter(_ sense: TaktSpeakerSense) -> String {
        switch sense {
        case .diarization:
            return "Turns follow voice changes. The transcript stays in the words that were spoken."
        case .pause:
            return "Turns follow pauses. The transcript stays in the words that were spoken."
        }
    }

    private func renameSpeaker(speakerIndex: Int, name: String) {
        guard var meeting = draft else { return }
        meeting.lines = TaktMeetingChat.rename(speakerIndex: speakerIndex, to: name, in: meeting.lines)
        draft = meeting
        persist()
    }

    private func drop(_ id: UUID, bucket: NoteEdit.Bucket) {
        guard var meeting = draft, var interpretation = meeting.interpretation else { return }
        switch bucket {
        case .decision: interpretation.decisions.removeAll { $0.id == id }
        case .action: interpretation.actions.removeAll { $0.id == id }
        case .question: interpretation.openQuestions.removeAll { $0.id == id }
        }
        meeting.interpretation = interpretation
        draft = meeting
        persist()
    }

    private func confirm(_ id: UUID, bucket: NoteEdit.Bucket) {
        guard var meeting = draft, var interpretation = meeting.interpretation else { return }
        func mark(_ notes: inout [TaktCitedNote]) {
            if let index = notes.firstIndex(where: { $0.id == id }) {
                notes[index].sourceLabel = "Confirmed by you"
            }
        }
        switch bucket {
        case .decision: mark(&interpretation.decisions)
        case .action: mark(&interpretation.actions)
        case .question: mark(&interpretation.openQuestions)
        }
        meeting.interpretation = interpretation
        draft = meeting
        persist()
    }

    private func applyEdit() {
        guard let edit = editingNote, var meeting = draft, var interpretation = meeting.interpretation else { return }
        let text = edit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            drop(edit.id, bucket: edit.bucket)
            editingNote = nil
            return
        }
        func rewrite(_ notes: inout [TaktCitedNote]) {
            if let index = notes.firstIndex(where: { $0.id == edit.id }) {
                notes[index].text = text
                notes[index].sourceLabel = "Corrected by you"
            }
        }
        switch edit.bucket {
        case .decision: rewrite(&interpretation.decisions)
        case .action: rewrite(&interpretation.actions)
        case .question: rewrite(&interpretation.openQuestions)
        }
        meeting.interpretation = interpretation
        draft = meeting
        editingNote = nil
        persist()
    }

    private func persist() {
        guard let draft else { return }
        store.updateInterpretation(draft)
    }
}

/// Messages-style meeting transcript: one thread, stable speaker sides, copy and rename.
struct TaktMeetingChatTranscript: View {
    let lines: [TaktTranscriptLine]
    var partialText: String = ""
    var partialLanguage: String? = nil
    var speakerSense: TaktSpeakerSense = .pause
    var editableSpeakers: Bool = false
    var onRename: (Int, String) -> Void
    var onCorrect: ((UUID, String) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var revealedTimes: Set<UUID> = []
    @State private var renamingSpeaker: Int?
    @State private var renameDraft = ""
    @State private var correctingLine: TaktTranscriptLine?
    @State private var correctionDraft = ""
    @State private var display = TaktTranscriptDisplaySession.current
    @State private var expandedClusterIDs: Set<Int> = []
    @State private var tapTimeUsed = TaktTranscriptDisplaySession.tapTimeUsed
    @State private var copyUsed = TaktTranscriptDisplaySession.copyUsed
    @State private var nameSpeakerUsed = TaktTranscriptDisplaySession.nameSpeakerUsed

    var body: some View {
        let clusters = TaktMeetingChat.clusters(
            from: lines,
            partialText: partialText,
            partialLanguage: partialLanguage
        )
        let mixedLanguages = TaktTranscriptLanguage.isMixed(lines)
        let typedNames = TaktMeetingChat.hasTypedNames(in: lines)
        VStack(alignment: .leading, spacing: 12) {
            if !clusters.isEmpty {
                transcriptToolbar(mixedLanguages: mixedLanguages, typedNames: typedNames)
            }
            if clusters.isEmpty {
                Text("Waiting for speech…")
                    .foregroundStyle(.secondary)
            }
            ForEach(clusters) { cluster in
                clusterView(cluster, mixedLanguages: mixedLanguages)
            }
            if let tip = quietTip {
                Text(tip)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if speakerSense == .pause, !lines.isEmpty {
                Text("Turns follow pauses until voices can be separated on this iPhone.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            display = TaktTranscriptDisplaySession.current
            tapTimeUsed = TaktTranscriptDisplaySession.tapTimeUsed
            copyUsed = TaktTranscriptDisplaySession.copyUsed
            nameSpeakerUsed = TaktTranscriptDisplaySession.nameSpeakerUsed
        }
        .alert("Name Speaker", isPresented: Binding(
            get: { renamingSpeaker != nil },
            set: { if !$0 { renamingSpeaker = nil } }
        )) {
            TextField("Name", text: $renameDraft)
            Button("Cancel", role: .cancel) {
                renamingSpeaker = nil
            }
            Button("Save") {
                if let speaker = renamingSpeaker {
                    onRename(speaker, renameDraft)
                    markNameSpeakerUsed()
                }
                renamingSpeaker = nil
            }
        } message: {
            Text("This name applies to every turn from that speaker. Leave it blank to keep Speaker \(renamingSpeaker ?? 1).")
        }
        .alert("Correct Line", isPresented: Binding(
            get: { correctingLine != nil },
            set: { if !$0 { correctingLine = nil } }
        )) {
            TextField("Spoken words", text: $correctionDraft)
            Button("Cancel", role: .cancel) {
                correctingLine = nil
            }
            Button("Save") {
                if let line = correctingLine {
                    onCorrect?(line.id, correctionDraft)
                }
                correctingLine = nil
            }
        } message: {
            Text("Keep the words that were spoken. Interpretation runs again from this transcript.")
        }
    }

    private var quietTip: String? {
        var parts: [String] = []
        if !tapTimeUsed { parts.append("Tap a bubble to show its time.") }
        if !copyUsed { parts.append("Long-press to copy.") }
        if editableSpeakers, !nameSpeakerUsed { parts.append("Tap a speaker to name them for the whole meeting.") }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ")
    }

    private func transcriptToolbar(mixedLanguages: Bool, typedNames: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                transcriptToggleRow(mixedLanguages: mixedLanguages)
                transcriptToggleGrid(mixedLanguages: mixedLanguages)
            }
            if typedNames {
                Picker("Speaker names", selection: Binding(
                    get: { display.prefersTypedNames },
                    set: { prefersTyped in
                        display.prefersTypedNames = prefersTyped
                        persistDisplay()
                    }
                )) {
                    Text("Names").tag(true)
                    Text("Speaker N").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Speaker names")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func transcriptToggleRow(mixedLanguages: Bool) -> some View {
        HStack(spacing: 4) {
            transcriptToggles(mixedLanguages: mixedLanguages)
            Spacer(minLength: 0)
        }
    }

    private func transcriptToggleGrid(mixedLanguages: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], alignment: .leading, spacing: 4) {
            transcriptToggles(mixedLanguages: mixedLanguages)
        }
    }

    @ViewBuilder
    private func transcriptToggles(mixedLanguages: Bool) -> some View {
        toolbarToggle(
            title: "Time",
            systemImage: "clock",
            isOn: display.showsTimestamps,
            hint: display.showsTimestamps ? "Hides timestamps" : "Shows timestamps"
        ) {
            display.toggleTimestamps()
            persistDisplay()
        }
        toolbarToggle(
            title: "Speakers",
            systemImage: "person.2",
            isOn: display.showsSpeakerLabels,
            hint: display.showsSpeakerLabels ? "Hides speaker labels" : "Shows speaker labels"
        ) {
            display.toggleSpeakerLabels()
            persistDisplay()
        }
        if mixedLanguages {
            toolbarToggle(
                title: "Language",
                systemImage: "globe",
                isOn: display.showsLanguageTags,
                hint: display.showsLanguageTags ? "Hides language tags" : "Shows language tags"
            ) {
                display.toggleLanguageTags()
                persistDisplay()
            }
        }
        toolbarToggle(
            title: display.collapsesClusters ? "Expand" : "Collapse",
            systemImage: display.collapsesClusters ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
            isOn: display.collapsesClusters,
            hint: display.collapsesClusters ? "Expands speaker turns" : "Collapses speaker turns"
        ) {
            display.toggleCollapsedClusters()
            expandedClusterIDs.removeAll()
            persistDisplay()
        }
    }

    private func toolbarToggle(
        title: String,
        systemImage: String,
        isOn: Bool,
        hint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body)
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(isOn ? TaktTheme.accent : Color.secondary)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isOn ? TaktTheme.accent.opacity(0.14) : Color(.tertiarySystemFill))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(hint)
    }

    private func persistDisplay() {
        TaktTranscriptDisplaySession.current = display
    }

    private func markTapTimeUsed() {
        tapTimeUsed = true
        TaktTranscriptDisplaySession.tapTimeUsed = true
    }

    private func markCopyUsed() {
        copyUsed = true
        TaktTranscriptDisplaySession.copyUsed = true
    }

    private func markNameSpeakerUsed() {
        nameSpeakerUsed = true
        TaktTranscriptDisplaySession.nameSpeakerUsed = true
    }

    private func isCollapsed(_ cluster: TaktChatCluster) -> Bool {
        if expandedClusterIDs.contains(cluster.id) { return false }
        return display.collapsesClusters
    }

    private func clusterView(_ cluster: TaktChatCluster, mixedLanguages: Bool) -> some View {
        let collapsed = isCollapsed(cluster)
        let bubbles = display.visibleBubbles(cluster.bubbles, collapsed: collapsed)
        let hidden = display.hiddenBubbleCount(cluster.bubbles, collapsed: collapsed)
        return VStack(alignment: cluster.alignTrailing ? .trailing : .leading, spacing: 4) {
            if display.showsTimestamps, cluster.showsTimestamp, let spokenAt = cluster.bubbles.first?.spokenAt {
                Text(spokenAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            speakerHeader(cluster, collapsed: collapsed, hiddenCount: hidden)
            ForEach(Array(bubbles.enumerated()), id: \.element.id) { index, bubble in
                bubbleRow(
                    bubble,
                    cluster: cluster,
                    isLast: index == bubbles.count - 1,
                    mixedLanguages: mixedLanguages
                )
            }
        }
    }

    @ViewBuilder
    private func speakerHeader(_ cluster: TaktChatCluster, collapsed: Bool, hiddenCount: Int) -> some View {
        let label = display.speakerLabel(displayName: cluster.speakerLabel, speakerIndex: cluster.speakerIndex)
        HStack(spacing: 6) {
            if cluster.alignTrailing { Spacer(minLength: 0) }
            if display.showsSpeakerLabels {
                if editableSpeakers {
                    Button {
                        renamingSpeaker = cluster.speakerIndex
                        renameDraft = cluster.bubbles.first?.lines.first?.speakerLabel ?? ""
                    } label: {
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(speakerTint(cluster.speakerIndex))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Names this speaker for the whole meeting")
                } else {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                }
            }
            if cluster.bubbles.count > 1 {
                Button {
                    if collapsed {
                        expandedClusterIDs.insert(cluster.id)
                    } else if display.collapsesClusters {
                        expandedClusterIDs.remove(cluster.id)
                    } else {
                        display.collapsesClusters = true
                        persistDisplay()
                    }
                } label: {
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "Expand \(label)" : "Collapse \(label)")
            }
            if !cluster.alignTrailing { Spacer(minLength: 0) }
        }
        if collapsed, hiddenCount > 0 {
            Text(hiddenCount == 1 ? "1 earlier line" : "\(hiddenCount) earlier lines")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func bubbleRow(
        _ bubble: TaktChatBubble,
        cluster: TaktChatCluster,
        isLast: Bool,
        mixedLanguages: Bool
    ) -> some View {
        let label = display.speakerLabel(displayName: cluster.speakerLabel, speakerIndex: cluster.speakerIndex)
        return HStack(alignment: .bottom, spacing: 6) {
            if cluster.alignTrailing { Spacer(minLength: 48) }
            if !cluster.alignTrailing {
                avatar(cluster: cluster, visible: isLast)
            }
            VStack(alignment: cluster.alignTrailing ? .trailing : .leading, spacing: 2) {
                Text(bubble.text)
                    .font(.body)
                    .foregroundStyle(bubble.isPartial ? .secondary : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(bubbleFill(speakerIndex: cluster.speakerIndex, partial: bubble.isPartial))
                    )
                    .onTapGesture {
                        toggleRevealedTime(bubble.id)
                    }
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = bubble.text
                            markCopyUsed()
                        }
                        Button(
                            revealedTimes.contains(bubble.id) ? "Hide Time" : "Show Time",
                            systemImage: "clock"
                        ) {
                            toggleRevealedTime(bubble.id)
                        }
                        if editableSpeakers {
                            Button("Name Speaker", systemImage: "person") {
                                renamingSpeaker = cluster.speakerIndex
                                renameDraft = bubble.lines.first?.speakerLabel ?? ""
                            }
                        }
                        if onCorrect != nil, let line = bubble.lines.first, bubble.lines.count == 1 {
                            Button("Correct Line", systemImage: "pencil") {
                                correctingLine = line
                                correctionDraft = line.text
                            }
                        }
                    }
                if display.showsTimestamps, revealedTimes.contains(bubble.id), let spokenAt = bubble.spokenAt {
                    Text(spokenAt.formatted(date: .omitted, time: .standard))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if display.shouldShowLanguageTags(mixedLanguages: mixedLanguages), let language = bubble.language {
                    Text(TaktTranscriptLanguage.displayName(for: language))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if cluster.alignTrailing {
                avatar(cluster: cluster, visible: isLast)
            }
            if !cluster.alignTrailing { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(bubble.text)")
        .accessibilityHint("Tap to show the time. Long press to copy.")
        .accessibilityAction(named: "Copy") {
            UIPasteboard.general.string = bubble.text
            markCopyUsed()
        }
        .accessibilityAction(named: revealedTimes.contains(bubble.id) ? "Hide Time" : "Show Time") {
            toggleRevealedTime(bubble.id)
        }
    }

    private func toggleRevealedTime(_ id: UUID) {
        if revealedTimes.contains(id) {
            revealedTimes.remove(id)
        } else {
            revealedTimes.insert(id)
            markTapTimeUsed()
        }
    }

    private func avatar(cluster: TaktChatCluster, visible: Bool) -> some View {
        Text(avatarInitials(cluster.speakerLabel))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(Circle().fill(speakerTint(cluster.speakerIndex)))
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
    }

    private func avatarInitials(_ label: String) -> String {
        let parts = label.split(separator: " ")
        if label.hasPrefix("Speaker "), let number = parts.last {
            return String(number.prefix(2))
        }
        let letters = parts.prefix(2).compactMap { $0.first }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    private func speakerTint(_ speakerIndex: Int) -> Color {
        let palette: [Color] = [
            Color(.systemGray),
            Color.blue,
            Color.green,
            Color.orange,
            Color.purple,
            Color.pink
        ]
        let index = max(speakerIndex, 1) - 1
        return palette[index % palette.count]
    }

    private func bubbleFill(speakerIndex: Int, partial: Bool) -> Color {
        if partial {
            return Color(.tertiarySystemFill)
        }
        if speakerIndex % 2 == 0 {
            return Color.blue.opacity(colorScheme == .dark ? 0.35 : 0.18)
        }
        return Color(.secondarySystemFill)
    }
}

struct TaktKnowledgeEditorView: View {
    let card: TaktKnowledgeCard?
    @EnvironmentObject private var store: TaktMeetingStore
    @Environment(\.dismiss) private var dismiss
    @State private var topic = ""
    @State private var note = ""
    @State private var kind: TaktKnowledgeKind = .userNote

    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $kind) {
                    ForEach(TaktKnowledgeKind.allCases, id: \.self) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                TextField("Topic", text: $topic)
                TextField("Note", text: $note, axis: .vertical)
            }
            .navigationTitle(card == nil ? "Add Knowledge" : "Edit Knowledge")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let card {
                    topic = card.topic
                    note = card.note
                    kind = card.kind
                }
            }
        }
    }

    private func save() {
        let saved = TaktKnowledgeCard(
            id: card?.id ?? UUID(),
            topic: topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : topic,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            meetingID: card?.meetingID,
            learnedAt: Date(),
            hitCount: card?.hitCount ?? 1,
            kind: kind,
            userEntered: true
        )
        store.upsertKnowledge(saved)
        dismiss()
    }
}
