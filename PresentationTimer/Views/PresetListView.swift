import SwiftUI
import UniformTypeIdentifiers

struct PresetListView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @Environment(\.taktLaunchPresentation) private var launchPresentation
    @Environment(\.colorScheme) private var colorScheme

    @State private var importError: String?
    @State private var showImportError = false
    @State private var isImporting = false
    @State private var showPitchBrief = false

    var body: some View {
        NavigationStack {
            Group {
                if presetStore.presets.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(presetStore.presets) { preset in
                            HStack(alignment: .center, spacing: 12) {
                                NavigationLink {
                                    PresetEditorView(preset: preset)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(preset.name)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(planCaption(preset))
                                            .font(.subheadline)
                                            .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                                    }
                                    .padding(.vertical, 4)
                                }
                                Button("Start") {
                                    beginRunIfAllowed(with: preset)
                                }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(TaktTheme.accent)
                                .disabled(preset.segments.isEmpty)
                                .accessibilityLabel("Start \(preset.name)")
                            }
                            .contextMenu {
                                Button("Start") {
                                    beginRunIfAllowed(with: preset)
                                }
                            }
                        }
                        .onDelete(perform: presetStore.delete)
                    }
                }
            }
            .navigationTitle("Plans")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New plan") {
                            let p = Preset(name: "Untitled talk", segments: [Segment(title: "Slide 1", durationSeconds: 180)])
                            presetStore.upsert(p)
                        }
                        Button("Draft a pitch") {
                            showPitchBrief = true
                        }
                        Button("Import JSON…") {
                            isImporting = true
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Add or import plan")
                }
            }
        }
        .sheet(isPresented: $showPitchBrief) {
            TaktPitchBriefView()
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let data = try Data(contentsOf: url)
                    try presetStore.importPreset(from: data)
                } catch {
                    importError = error.localizedDescription
                    showImportError = true
                    CrashReporting.recordError(error)
                }
            case .failure(let error):
                importError = error.localizedDescription
                showImportError = true
            }
        }
        .alert("Import failed", isPresented: $showImportError, presenting: importError) { _ in
            Button("OK", role: .cancel) {}
        } message: { msg in
            Text(msg)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("No plans yet")
                .font(.title2.weight(.semibold))
            Text("Add a talk with timed segments. You can start it from here or from Home.")
                .font(.body)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("New plan") {
                let p = Preset(name: "Untitled talk", segments: [Segment(title: "Slide 1", durationSeconds: 180)])
                presetStore.upsert(p)
            }
            .buttonStyle(.borderedProminent)
            .tint(TaktTheme.accent)
            .padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .taktScreenBackground()
    }

    private func planCaption(_ preset: Preset) -> String {
        let count = preset.segments.count
        let word = count == 1 ? "segment" : "segments"
        let total = TaktTimeDisplay.elapsedClock(preset.segments.reduce(0) { $0 + $1.durationSeconds })
        return "\(count) \(word) · \(total)"
    }

    /// Uses the same `ContentView` session shell as Home (mini timer, Live Activity, single full-screen cover).
    private func beginRunIfAllowed(with preset: Preset) {
        guard !preset.segments.isEmpty else { return }
        launchPresentation?(preset)
    }
}

#Preview {
    PresetListView()
        .environmentObject(PresetStore())
        .environmentObject(TimerEngine())
}
