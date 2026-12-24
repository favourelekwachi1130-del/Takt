import SwiftUI

/// Always-visible summary when a talk is active but the full-screen timer is dismissed.
/// Interaction (tap / drag) is handled by ``DraggableFloatingMiniBar``.
struct MiniTimerBar: View {
    let presetName: String
    let remainingLabel: String
    let segmentLabel: String
    let ringPhase: TaktTheme.SessionRingPhase
    let isPaused: Bool
    let isCompleted: Bool
    /// Engine not running yet (e.g. countdown running in full screen only) — still show the bar after minimize.
    var isIdleEngine: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var statusTitle: String {
        if isCompleted { return "Talk finished" }
        if isPaused { return "Paused" }
        if isIdleEngine { return "Starting" }
        return "Live"
    }

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(TaktTheme.sessionRingColor(for: ringPhase))
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isPaused ? Color.orange : TaktTheme.secondaryLabel(for: colorScheme))
                Text(presetName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !isCompleted && !isIdleEngine {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(remainingLabel)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text(segmentLabel)
                        .font(.caption2)
                        .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
                        .lineLimit(1)
                }
            } else if isIdleEngine {
                Text("Open")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TaktTheme.accent)
            } else {
                Text("Review")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TaktTheme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .background(
            RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                .fill(TaktTheme.cardBackground(for: colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                        .stroke(TaktTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 10, y: 4)
        )
        .contentShape(RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous))
    }
}

#Preview {
    VStack {
        Spacer()
        MiniTimerBar(
            presetName: "Keynote",
            remainingLabel: "4:12",
            segmentLabel: "Segment 2 of 5",
            ringPhase: .steady,
            isPaused: false,
            isCompleted: false
        )
        .padding()
    }
    .taktScreenBackground()
}
