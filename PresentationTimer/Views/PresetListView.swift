import SwiftUI
import UniformTypeIdentifiers

struct PresetListView: View {
    @EnvironmentObject private var presetStore: PresetStore
    @Environment(\.taktLaunchPresentation) private var launchPresentation
    @Environment(\.taktOpenSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    @State private var importError: String?
    @State private var showImportError = false
    @State private var isImporting = false
    @State private var showPitchBrief = false
    @State private var selectedPlanID: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if presetStore.presets.isEmpty {
                    emptyState
                } else {
                    TaktFoldSplit {
                        plansList(showsStart: true, selectable: false)
                    } primary: { fold in
                        if TaktWindowLayout.foldIsVertical(fold) {
                            plansList(showsStart: false, selectable: true)
                        } else {
                            selectedPlanPane(showsActions: false)
                        }
                    } secondary: { fold in
                        if TaktWindowLayout.foldIsVertical(fold) {
                            selectedPlanPane(showsActions: true)
                        } else {
                            plansList(showsStart: true, selectable: true)
                        }
                    }
                }
            }
            .navigationTitle("Plans")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") {
                        openSettings?()
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Plan") {
                            let p = Preset(name: "Untitled talk", segments: [Segment(title: "Slide 1", durationSeconds: 180)])
                            presetStore.upsert(p)
                        }
                        Button("Draft a Pitch") {
                            showPitchBrief = true
                        }
                        Button("Import JSON…") {
                            isImporting = true
                        }
                    } label: {
                        Label("Add or Import Plan", systemImage: "plus")
                    }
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
        .alert("Import Failed", isPresented: $showImportError, presenting: importError) { _ in
            Button("OK", role: .cancel) {}
        } message: { msg in
            Text(msg)
        }
    }

    private var selectedPlan: Preset? {
        if let selectedPlanID, let match = presetStore.presets.first(where: { $0.id == selectedPlanID }) {
            return match
        }
        return presetStore.presets.first
    }

    private func plansList(showsStart: Bool, selectable: Bool) -> some View {
        List {
            ForEach(presetStore.presets) { preset in
                HStack(alignment: .center, spacing: 12) {
                    if selectable {
                        Button {
                            selectedPlanID = preset.id
                        } label: {
                            planLabel(preset)
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            PresetEditorView(preset: preset)
                        } label: {
                            planLabel(preset)
                        }
                    }
                    if showsStart {
                        Button("Start") {
                            beginRunIfAllowed(with: preset)
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(TaktTheme.accent)
                        .disabled(preset.segments.isEmpty)
                        .accessibilityLabel("Start \(preset.name)")
                    }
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

    private func planLabel(_ preset: Preset) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(preset.name)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
            Text(planCaption(preset))
                .font(.subheadline)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func selectedPlanPane(showsActions: Bool) -> some View {
        if let preset = selectedPlan {
            List {
                Section {
                    Text(preset.name)
                        .font(.title2.weight(.semibold))
                    Text(planCaption(preset))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(preset.segments.prefix(6)) { segment in
                        HStack {
                            Text(segment.title)
                            Spacer()
                            Text(TaktTimeDisplay.elapsedClock(segment.durationSeconds))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if showsActions {
                        Button {
                            beginRunIfAllowed(with: preset)
                        } label: {
                            Text("Start")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TaktTheme.accent)
                        .disabled(preset.segments.isEmpty)
                        NavigationLink("Edit Plan") {
                            PresetEditorView(preset: preset)
                        }
                    }
                }
            }
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Plans Yet", systemImage: "list.bullet")
        } description: {
            Text("Add a talk with timed segments. You can start it from here or from Talks.")
        } actions: {
            Button("New Plan") {
                let p = Preset(name: "Untitled talk", segments: [Segment(title: "Slide 1", durationSeconds: 180)])
                presetStore.upsert(p)
            }
            .buttonStyle(.borderedProminent)
            .tint(TaktTheme.accent)
        }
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
