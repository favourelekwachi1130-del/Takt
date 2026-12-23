import SwiftUI
import UIKit

struct TaktMeetingsView: View {
    @EnvironmentObject private var store: TaktMeetingStore
    @EnvironmentObject private var assistant: TaktMeetingAssistant
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.taktHasActiveSession) private var hasActiveSession

    @State private var title = ""
    @State private var source: TaktListenSource = .iPhoneMicrophone
    @State private var consent = false
    @State private var selected: TaktMeetingRecord?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if assistant.isListening {
                        listeningCard
                    } else {
                        startCard
                    }
                } header: {
                    Text("Listen")
                } footer: {
                    Text("Recording is on-device. Start only after the room knows you are listening. The MagSafe listener is used when that accessory is the microphone; otherwise use the iPhone.")
                }

                Section("What Takt remembers") {
                    if store.knowledge.isEmpty {
                        Text("Decisions and actions from finished meetings show up here and are used the next time you listen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.knowledge.prefix(12)) { card in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(card.topic)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                                Text(card.note)
                                    .font(.subheadline)
                                Text("Seen \(card.hitCount) time\(card.hitCount == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Meetings") {
                    if store.meetings.isEmpty {
                        Text("No meetings yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.meetings) { meeting in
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
                    }
                }
            }
            .navigationTitle("Meetings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Refresh hardware") {
                        assistant.refreshHardware()
                    }
                }
            }
            .sheet(item: $selected) { meeting in
                TaktMeetingRecapView(meeting: meeting)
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

    private var startCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Meeting title", text: $title)
            Picker("Listen with", selection: $source) {
                ForEach(TaktListenSource.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
            hardwareStatus
            Toggle("Everyone in the room has been told this is being recorded", isOn: $consent)
            Button {
                assistant.startListening(title: title, source: source, consentGranted: consent)
            } label: {
                Label("Start listening", systemImage: "waveform.circle.fill")
            }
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
                .font(.title.monospacedDigit().weight(.semibold))
            Text(assistant.activeMeeting?.source.displayName ?? "Listening")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !assistant.partialText.isEmpty {
                Text(assistant.partialText)
                    .font(.body)
            } else if let last = assistant.liveLines.last {
                Text(last.text)
                    .font(.body)
            } else {
                Text("Waiting for speech…")
                    .foregroundStyle(.secondary)
            }
            Button("Stop and interpret", role: .destructive) {
                if let finished = assistant.stopAndInterpret() {
                    selected = finished
                    consent = false
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recording. \(TaktTimeDisplay.elapsedClock(assistant.elapsed)) elapsed.")
    }

    @ViewBuilder
    private var hardwareStatus: some View {
        if source == .magSafeListener {
            if assistant.hardware.connected {
                Text("MagSafe listener connected\(assistant.hardware.inputName.map { ": \($0)" } ?? "").")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("MagSafe listener is not connected. Attach the Takt listener, or switch to the iPhone microphone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func meetingLine(_ meeting: TaktMeetingRecord) -> String {
        let duration: String
        if let ended = meeting.endedAt {
            duration = TaktTimeDisplay.elapsedClock(ended.timeIntervalSince(meeting.startedAt))
        } else {
            duration = "In progress"
        }
        return "\(meeting.source.displayName) · \(duration)"
    }
}

struct TaktMeetingRecapView: View {
    let meeting: TaktMeetingRecord
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Interpretation") {
                    Text(meeting.interpretation?.summary ?? "No interpretation was stored.")
                }
                noteSection("Decisions", meeting.interpretation?.decisions ?? [])
                noteSection("Actions", meeting.interpretation?.actions ?? [])
                noteSection("Open questions", meeting.interpretation?.openQuestions ?? [])
                noteSection("Remembered from earlier meetings", meeting.interpretation?.remembered ?? [])
                Section("Transcript") {
                    if meeting.lines.isEmpty {
                        Text("Nothing was captured.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(meeting.lines) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.text)
                                Text(line.spokenAt.formatted(date: .omitted, time: .standard))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(meeting.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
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
}
