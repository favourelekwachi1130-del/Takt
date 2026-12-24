import SwiftUI
import UIKit

/// One row for rehearsal mode: planned vs actual wall time in a segment.
struct SessionRehearsalRow: Identifiable, Hashable {
    let index: Int
    let title: String
    let plannedSeconds: TimeInterval
    let actualSeconds: TimeInterval

    var id: Int { index }

    static func build(segments: [Segment], actuals: [TimeInterval]) -> [SessionRehearsalRow] {
        actuals.indices.compactMap { i in
            guard segments.indices.contains(i) else { return nil }
            let s = segments[i]
            return SessionRehearsalRow(
                index: i,
                title: s.title,
                plannedSeconds: s.durationSeconds,
                actualSeconds: actuals[i]
            )
        }
    }

    var deltaSeconds: TimeInterval {
        actualSeconds - plannedSeconds
    }
}

/// Post-session recap shown after a completed talk.
struct SessionSummaryView: View {
    let presetName: String
    let segmentCount: Int
    let wallSeconds: TimeInterval?
    let plannedTotalSeconds: TimeInterval
    var rehearsalRows: [SessionRehearsalRow]?
    var onDone: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    hero
                    facts
                    if let rows = rehearsalRows, !rows.isEmpty {
                        rehearsalList(rows)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .taktScreenBackground()
            .navigationTitle(presetName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    shareButton
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onDone()
                } label: {
                    Text("Done")
                }
                .buttonStyle(TaktPrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .background(TaktTheme.background(for: colorScheme).opacity(0.96))
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Talk complete")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TaktTheme.accent)
            Text(sessionTimeLabel)
                .font(.system(size: 56, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(paceLine)
                .font(.body)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var facts: some View {
        VStack(spacing: 0) {
            factRow(title: "Planned", value: formatDuration(plannedTotalSeconds))
            Divider().padding(.leading, 16)
            factRow(title: "Segments", value: "\(segmentCount)")
            if let wallSeconds {
                Divider().padding(.leading, 16)
                factRow(title: "Difference", value: deltaLabel(wallSeconds - plannedTotalSeconds))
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
    }

    private func factRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
            Spacer()
            Text(value)
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }

    private func rehearsalList(_ rows: [SessionRehearsalRow]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Segments")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.body.weight(.semibold))
                            Text("Planned \(formatDuration(row.plannedSeconds))")
                                .font(.caption)
                                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(formatDuration(row.actualSeconds))
                                .font(.body.weight(.semibold).monospacedDigit())
                            Text(deltaLabel(row.deltaSeconds))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(deltaColor(row.deltaSeconds))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    if index < rows.count - 1 {
                        Divider().padding(.leading, 16)
                    }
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
        }
    }

    @ViewBuilder
    private var shareButton: some View {
        if let url = recapImageURL() {
            ShareLink(
                item: url,
                subject: Text("Takt session — \(presetName)"),
                message: Text("Session recap from Takt."),
                preview: SharePreview("Takt recap", image: Image(systemName: "photo.on.rectangle.angled"))
            ) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Share recap image")
        }
    }

    private var sessionTimeLabel: String {
        wallSeconds.map { formatDuration($0) } ?? "—"
    }

    private var paceLine: String {
        let planned = formatDuration(plannedTotalSeconds)
        guard let wallSeconds else {
            return "Planned \(planned)"
        }
        return "\(deltaLabel(wallSeconds - plannedTotalSeconds)) · planned \(planned)"
    }

    private func recapImageURL() -> URL? {
        let card = RecapShareCard(
            presetName: presetName,
            plannedTotal: formatDuration(plannedTotalSeconds),
            sessionTime: wallSeconds.map { formatDuration($0) } ?? "—",
            segmentCount: segmentCount,
            rehearsalRows: rehearsalRows ?? []
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = UIScreen.main.scale
        guard let uiImage = renderer.uiImage, let data = uiImage.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("takt-recap-\(UUID().uuidString).png")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func formatDuration(_ s: TimeInterval) -> String {
        TaktTimeDisplay.elapsedClock(s)
    }

    private func deltaLabel(_ d: TimeInterval) -> String {
        let absSec = TaktTimeDisplay.elapsedSeconds(abs(d))
        if absSec < 2 {
            return "On plan"
        }
        let clock = TaktTimeDisplay.clock(seconds: absSec)
        if d > 0 {
            return "\(clock) over"
        }
        return "\(clock) under"
    }

    private func deltaColor(_ d: TimeInterval) -> Color {
        if abs(d) < 2 { return TaktTheme.secondaryLabel(for: colorScheme) }
        if d > 0 { return TaktTheme.accentSecondary }
        return TaktTheme.secondaryLabel(for: colorScheme)
    }
}

private struct RecapShareCard: View {
    let presetName: String
    let plannedTotal: String
    let sessionTime: String
    let segmentCount: Int
    let rehearsalRows: [SessionRehearsalRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "timer")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(TaktTheme.primaryFill)
                Spacer()
                Text("Takt")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(presetName)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)

            Text(sessionTime)
                .font(.system(size: 44, weight: .semibold))
                .monospacedDigit()

            VStack(alignment: .leading, spacing: 6) {
                row("Planned total", plannedTotal)
                row("Segments", "\(segmentCount)")
            }
            .font(.subheadline)

            if !rehearsalRows.isEmpty {
                Divider()
                ForEach(Array(rehearsalRows.prefix(6))) { r in
                    HStack {
                        Text(r.title)
                            .lineLimit(1)
                        Spacer()
                        Text(TaktTimeDisplay.elapsedClock(r.actualSeconds))
                            .font(.body.weight(.semibold).monospacedDigit())
                    }
                    .font(.caption)
                }
                if rehearsalRows.count > 6 {
                    Text("+\(rehearsalRows.count - 6) more")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 360, height: 420, alignment: .topLeading)
        .background(TaktTheme.heroShareCardFill)
        .foregroundStyle(.white)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .foregroundStyle(.secondary)
            Spacer()
            Text(v)
                .fontWeight(.semibold)
        }
    }
}

#Preview {
    SessionSummaryView(
        presetName: "Keynote",
        segmentCount: 5,
        wallSeconds: 1834,
        plannedTotalSeconds: 1800,
        rehearsalRows: [
            SessionRehearsalRow(index: 0, title: "Intro", plannedSeconds: 120, actualSeconds: 118),
            SessionRehearsalRow(index: 1, title: "Body", plannedSeconds: 300, actualSeconds: 312)
        ],
        onDone: {}
    )
}
