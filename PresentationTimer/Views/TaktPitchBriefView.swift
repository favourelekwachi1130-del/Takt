import SwiftUI
import UniformTypeIdentifiers

struct TaktPitchBriefView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.taktLaunchPresentation) private var launchPresentation

    @State private var topic = ""
    @State private var audience = ""
    @State private var tone: TaktPitchTone = .keynote
    @State private var slideCount = 6
    @State private var minutes = 10
    @State private var isComposing = false
    @State private var isAnalyzing = false
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var presentation: TaktAnalyzedPresentation?
    @State private var composedPreset: Preset?
    @State private var composedDeck: TaktPitchDeck?

    var onCreated: ((Preset) -> Void)? = nil

    var body: some View {
        NavigationStack {
            Form {
                if let composedPreset, let composedDeck {
                    composedSection(preset: composedPreset, deck: composedDeck)
                }
                Section("Presentation") {
                    Button(presentation == nil ? "Choose Presentation" : "Replace Presentation") {
                        isImporting = true
                    }
                    .disabled(isAnalyzing || isComposing)
                    if isAnalyzing {
                        Text("Reading the slides on this iPhone…")
                            .foregroundStyle(.secondary)
                    }
                    if let presentation {
                        Text("\(presentation.sourceName) · \(presentation.slides.count) slides")
                        Text(deckRead(presentation).headline)
                            .font(.subheadline)
                        if deckRead(presentation).missingAsk {
                            Text("Add the ask in the room, or put it on the last slide before you rehearse.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(presentation.slides, id: \.index) { slide in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(slide.title)
                                    .font(.headline)
                                if !slide.text.isEmpty {
                                    Text(slide.text)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                            }
                        }
                    } else {
                        Text("PDF, PowerPoint, a slide image, or a text deck. Takt reads the slides on this iPhone and writes the pitch from that text.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Talk") {
                    TextField("Topic", text: $topic)
                    TextField("Audience", text: $audience)
                    Picker("Tone", selection: $tone) {
                        ForEach(TaktPitchTone.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    if presentation == nil {
                        Stepper("Slides: \(slideCount)", value: $slideCount, in: 2...20)
                    }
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
                    Button(composedPreset == nil ? "Compose" : "Compose Again", systemImage: "text.badge.plus") {
                        Task { await compose() }
                    }
                    .disabled(!canCompose)
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: TaktPresentationAnalyzer.supportedTypes,
                allowsMultipleSelection: false
            ) { result in
                Task { await importPresentation(result) }
            }
        }
    }

    private func deckRead(_ presentation: TaktAnalyzedPresentation) -> TaktOfficeDeckRead {
        TaktOfficeReasoner.read(deck: presentation.pitchSlides)
    }

    private var canCompose: Bool {
        !isComposing && !isAnalyzing && !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func importPresentation(_ result: Result<[URL], Error>) async {
        switch result {
        case .failure:
            errorMessage = "That presentation could not be opened."
        case .success(let urls):
            guard let url = urls.first else { return }
            isAnalyzing = true
            errorMessage = nil
            defer { isAnalyzing = false }
            do {
                let analyzed = try await TaktPresentationAnalyzer.analyze(url: url)
                presentation = analyzed
                if topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    topic = analyzed.slides.first?.title ?? analyzed.sourceName
                }
            } catch TaktPresentationAnalyzeError.empty {
                errorMessage = "No slide text was found in that file."
            } catch TaktPresentationAnalyzeError.unsupported {
                errorMessage = "Use a PDF, PowerPoint, slide image, or text deck."
            } catch {
                errorMessage = "That presentation could not be read on this iPhone."
            }
        }
    }

    private func compose() async {
        isComposing = true
        defer { isComposing = false }
        let brief: TaktPitchBrief
        if let presentation {
            brief = TaktPitchBrief(
                topic: topic,
                audience: audience,
                slides: presentation.pitchSlides,
                totalSeconds: TimeInterval(minutes * 60),
                tone: tone
            )
        } else {
            brief = TaktPitchBrief(
                topic: topic,
                audience: audience,
                slideCount: slideCount,
                totalSeconds: TimeInterval(minutes * 60),
                tone: tone
            )
        }
        do {
            await TaktOfficeModel.shared.prepare()
            let deck = try await TaktOfficeComposer.composeDeck(for: brief, using: TaktOfficeModel.shared)
            let preset = Preset(pitchDeck: deck, name: topic)
            presetStore.upsert(preset)
            if let presentation {
                TaktOfficeDeckStore.shared.save(presetID: preset.id, presentation: presentation)
                TaktOfficeModel.shared.ingestSavedDeck(presentation, presetID: preset.id)
            }
            composedDeck = deck
            composedPreset = preset
            onCreated?(preset)
        } catch {
            errorMessage = "The pitch could not be composed. Try a longer talk or fewer slides."
        }
    }

    @ViewBuilder
    private func composedSection(preset: Preset, deck: TaktPitchDeck) -> some View {
        Section("Generated pitch") {
            Text("\(preset.segments.count) slides · \(TaktTimeDisplay.elapsedClock(preset.plannedDuration))")
                .foregroundStyle(.secondary)
            ForEach(deck.slides, id: \.index) { pitch in
                let seconds = deck.pacing.allocations.first(where: { $0.index == pitch.index })?.seconds ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    Text(pitch.title)
                        .font(.headline)
                    Text("Target ~\(TaktTimeDisplay.elapsedClock(TimeInterval(seconds)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(pitch.hook)
                        .font(.subheadline)
                    ForEach(pitch.talkingPoints, id: \.self) { point in
                        Text(point)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button("Rehearse this pitch") {
                TaktUserSettings.beginGeneratedPitchRehearsal()
                dismiss()
                launchPresentation?(preset)
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
