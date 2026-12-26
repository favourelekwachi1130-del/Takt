import SwiftUI

struct TaktPitchBriefView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @Environment(\.dismiss) private var dismiss

    @State private var topic = ""
    @State private var audience = ""
    @State private var tone: TaktPitchTone = .keynote
    @State private var slideCount = 6
    @State private var minutes = 10
    @State private var isComposing = false
    @State private var errorMessage: String?

    var onCreated: ((Preset) -> Void)? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Talk") {
                    TextField("Topic", text: $topic)
                    TextField("Audience", text: $audience)
                    Picker("Tone", selection: $tone) {
                        ForEach(TaktPitchTone.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    Stepper("Slides: \(slideCount)", value: $slideCount, in: 2...20)
                    Stepper("Minutes: \(minutes)", value: $minutes, in: 2...60)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Draft a Pitch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Compose", systemImage: "text.badge.plus") {
                        Task { await compose() }
                    }
                    .disabled(isComposing || topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func compose() async {
        isComposing = true
        defer { isComposing = false }
        let brief = TaktPitchBrief(
            topic: topic,
            audience: audience,
            slideCount: slideCount,
            totalSeconds: TimeInterval(minutes * 60),
            tone: tone
        )
        do {
            let deck = try await TaktPitchDeckComposer().composeDeck(for: brief)
            let preset = Preset(pitchDeck: deck, name: topic)
            presetStore.upsert(preset)
            onCreated?(preset)
            dismiss()
        } catch {
            errorMessage = "The pitch could not be composed. Try a longer talk or fewer slides."
        }
    }
}
