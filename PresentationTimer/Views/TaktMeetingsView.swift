import SwiftUI
import UIKit

struct TaktMeetingsView: View {
    @EnvironmentObject private var store: TaktMeetingStore
    @EnvironmentObject private var assistant: TaktMeetingAssistant
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.taktHasActiveSession) private var hasActiveSession
    @Environment(\.taktOpenSettings) private var openSettings
    @ScaledMetric(relativeTo: .largeTitle) private var recordingFigureSize: CGFloat = 44

    @State private var title = ""
    @State private var source: TaktListenSource = .iPhoneMicrophone
    @State private var consent = false
    @State private var selected: TaktMeetingRecord?
    @State private var editingCard: TaktKnowledgeCard?
    @State private var showNewKnowledge = false

    var body: some View {
        NavigationStack {
            List {
                recoverySection
                listenSection
                knowledgeSection
                meetingsSection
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
                    .labelStyle(.iconOnly)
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
            .onChange(of: assistant.isListening) { _, listening in
                if listening {
                    UIApplication.shared.isIdleTimerDisabled = true
                } else if !hasActiveSession {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
        }
    }

    @ViewBuilder
    private var recoverySection: some View {
        let unfinished = store.unfinishedMeetings.filter { $0.id != assistant.activeMeeting?.id || !assistant.isListening }
        if !assistant.isListening, !unfinished.isEmpty {
            Section("Unfinished recording") {
                ForEach(unfinished) { meeting in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(meeting.title)
                            .font(.headline)
                        Text("\(meeting.lines.count) lines were saved before the app stopped.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Interpret") {
                                Task {
                                    selected = await assistant.interpretRecovered(meeting)
                                }
                            }
                            Button("Discard", role: .destructive) {
                                assistant.discardRecovered(meeting)
                            }
                        }
                    }
                }
            }
        }
    }

    private var listenSection: some View {
        Section {
            if assistant.isListening {
                listeningCard
            } else {
                startCard
            }
        } header: {
            Text("Listen")
        } footer: {
            Text("Recording and audio stay on this iPhone. Start only after the room knows you are listening. The MagSafe listener is used when that accessory is the microphone; otherwise use the iPhone. Speakers are labeled Speaker 1, Speaker 2 until you type a name.")
        }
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
                ContentUnavailableView("No Meetings Yet", systemImage: "waveform", description: Text("Start listening when the room knows you are recording."))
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
            TextField("Meeting title", text: $title)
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
            } label: {
                Label("Start Listening", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(TaktTheme.accent)
            .disabled(!consent || (source == .magSafeListener && !assistant.hardware.connected))
            if let error = assistant.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var listeningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recording", systemImage: "record.circle.fill")
                .foregroundStyle(.red)
                .font(.headline)
            Text(TaktTimeDisplay.elapsedClock(assistant.elapsed))
                .font(.system(size: recordingFigureSize, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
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
            if let error = assistant.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if assistant.liveLines.isEmpty && assistant.partialText.isEmpty {
                Text("Waiting for speech…")
                    .foregroundStyle(.secondary)
            } else {
                TaktMeetingChatTranscript(
                    lines: assistant.liveLines,
                    partialText: assistant.partialText,
                    speakerSense: assistant.speakerSense,
                    editableSpeakers: false,
                    speakerName: { _ in "" },
                    onRename: { _, _ in }
                )
            }
            Button("Stop and Interpret", role: .destructive) {
                Task {
                    if let finished = await assistant.stopAndInterpret() {
                        selected = finished
                        consent = false
                    }
                }
            }
        }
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
        } else {
            Text("MagSafe listener is not connected.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                    Section("Interpretation") {
                        Text(meeting.interpretation?.summary ?? "No interpretation was stored.")
                        if meeting.consentGrantedAt != nil {
                            Text("Consent recorded when listening started.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    audioSection(meeting)
                    editableNotes("Decisions", meeting.interpretation?.decisions ?? [], bucket: .decision)
                    editableNotes("Actions", meeting.interpretation?.actions ?? [], bucket: .action)
                    editableNotes("Open questions", meeting.interpretation?.openQuestions ?? [], bucket: .question)
                    noteSection("Remembered from earlier meetings", meeting.interpretation?.remembered ?? [])
                    transcriptSection(meeting)
                }
            }
            .navigationTitle(draft?.title ?? "Meeting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        persist()
                        dismiss()
                    }
                }
            }
            .onAppear {
                draft = store.meetings.first(where: { $0.id == meetingID })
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
                            Button("Cancel") { editingNote = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") { applyEdit() }
                        }
                    }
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
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.text)
                        Text(note.sourceLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                Text("Nothing was captured.")
                    .foregroundStyle(.secondary)
            } else {
                TaktMeetingChatTranscript(
                    lines: meeting.lines,
                    partialText: "",
                    speakerSense: meeting.speakerSense ?? .pause,
                    editableSpeakers: true,
                    speakerName: { turn in
                        draft?.lines.first(where: { $0.turnIndex == turn })?.speakerLabel ?? ""
                    },
                    onRename: { turn, name in
                        renameSpeaker(turn: turn, name: name)
                    }
                )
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
            return "Turns follow voice changes. Labels stay anonymous until you type a name."
        case .pause:
            return "Turns follow pauses. Labels stay anonymous until you type a name."
        }
    }

    private func renameSpeaker(turn: Int, name: String) {
        guard var meeting = draft else { return }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for index in meeting.lines.indices where meeting.lines[index].turnIndex == turn {
            meeting.lines[index].speakerLabel = label.isEmpty ? nil : label
        }
        draft = meeting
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

/// Group-chat transcript: one bubble per turn, anonymous speaker label, optional time.
struct TaktMeetingChatTranscript: View {
    let lines: [TaktTranscriptLine]
    var partialText: String = ""
    var speakerSense: TaktSpeakerSense = .pause
    var editableSpeakers: Bool = false
    var speakerName: (Int) -> String
    var onRename: (Int, String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let turns = groupedTurns
        VStack(alignment: .leading, spacing: 10) {
            ForEach(turns, id: \.turn) { group in
                bubble(group)
            }
            if !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bubble(
                    TurnGroup(
                        turn: (turns.last?.turn ?? -1) + 1,
                        lines: [
                            TaktTranscriptLine(
                                spokenAt: Date(),
                                text: partialText,
                                isFinal: false,
                                speakerIndex: turns.last?.lines.last?.speakerIndex,
                                turnIndex: (turns.last?.turn ?? -1) + 1
                            )
                        ]
                    ),
                    partial: true
                )
            }
            if speakerSense == .pause {
                Text("Turns follow pauses until voices can be separated on this iPhone.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var groupedTurns: [TurnGroup] {
        let grouped = Dictionary(grouping: lines, by: \.turnIndex)
        return grouped.keys.sorted().map { turn in
            TurnGroup(turn: turn, lines: grouped[turn] ?? [])
        }
    }

    private func bubble(_ group: TurnGroup, partial: Bool = false) -> some View {
        let first = group.lines.first
        let speakerIndex = first?.speakerIndex ?? (group.turn + 1)
        let anonymous = TaktSpeakerTurns.displayName(
            speakerLabel: nil,
            speakerIndex: first?.speakerIndex,
            turnIndex: group.turn
        )
        let shown = first.map { TaktSpeakerTurns.displayName(for: $0) } ?? anonymous
        let alignTrailing = speakerIndex % 2 == 0
        return HStack {
            if alignTrailing { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 6) {
                if editableSpeakers, !partial {
                    TextField(
                        anonymous,
                        text: Binding(
                            get: { speakerName(group.turn) },
                            set: { onRename(group.turn, $0) }
                        )
                    )
                    .font(.caption.weight(.semibold))
                    .textFieldStyle(.plain)
                } else {
                    Text(shown)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                }
                ForEach(group.lines) { line in
                    Text(line.text)
                        .font(.body)
                        .foregroundStyle(partial ? .secondary : .primary)
                    if line.isFinal {
                        Text(line.spokenAt.formatted(date: .omitted, time: .standard))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(bubbleFill(speakerIndex: speakerIndex, partial: partial))
            )
            if !alignTrailing { Spacer(minLength: 36) }
        }
        .accessibilityElement(children: .combine)
    }

    private func bubbleFill(speakerIndex: Int, partial: Bool) -> Color {
        if partial {
            return Color(.tertiarySystemFill)
        }
        return speakerIndex % 2 == 0
            ? TaktTheme.accent.opacity(0.16)
            : Color(.secondarySystemFill)
    }

    private struct TurnGroup {
        var turn: Int
        var lines: [TaktTranscriptLine]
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
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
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
