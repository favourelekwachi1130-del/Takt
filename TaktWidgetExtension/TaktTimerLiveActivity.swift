import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let taktIslandAccent = Color(red: 0.93, green: 0.48, blue: 0.14)
private let taktIslandBackground = Color(red: 0.09, green: 0.08, blue: 0.07)

struct TaktTimerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaktTimerAttributes.self) { context in
            TaktLiveActivityLockView(
                state: context.state,
                presetName: context.attributes.presetName,
                isStale: context.isStale
            )
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.segmentTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(context.state.isPaused ? "Paused" : segmentBadge(context.state))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TaktIslandPauseButton(isPaused: context.state.isPaused, iconOnly: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    islandTimerText(context.state, isStale: context.isStale)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.attributes.presetName)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        TaktIslandProgressBar(state: context.state, isStale: context.isStale)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
            } compactTrailing: {
                islandTimerText(context.state, isStale: context.isStale)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                islandTimerText(context.state, isStale: context.isStale)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 36)
            }
            .keylineTint(taktIslandAccent)
        }
    }
}

private func segmentBadge(_ state: TaktTimerAttributes.ContentState) -> String {
    let count = max(state.segmentCount, 1)
    let index = min(max(state.segmentIndex, 0), count - 1) + 1
    return "\(index) of \(count)"
}

/// Live countdown on the Dynamic Island. `pauseTime` holds the clock at 0:00
/// when the segment ends, so the Island cannot jump back to the full duration.
@ViewBuilder
private func islandTimerText(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> some View {
    if shouldFreezeTimer(state, isStale: isStale) {
        Text(taktFormatTime(frozenRemainingSeconds(state, isStale: isStale)))
    } else {
        Text(
            timerInterval: TaktTimeDisplay.countdownInterval(
                endDate: state.segmentEndDate,
                durationSeconds: state.segmentDurationSeconds,
                remainingSeconds: state.remainingSeconds
            ),
            pauseTime: state.segmentEndDate,
            countsDown: true,
            showsHours: false
        )
    }
}

private func shouldFreezeTimer(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> Bool {
    state.isPaused || isStale || state.remainingSeconds <= 0 || state.segmentEndDate <= .now
}

private func frozenRemainingSeconds(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> Int {
    if state.isPaused { return max(0, state.remainingSeconds) }
    if state.remainingSeconds <= 0 || state.segmentEndDate <= .now { return 0 }
    if isStale {
        return TaktTimeDisplay.countdownSeconds(state.segmentEndDate.timeIntervalSinceNow)
    }
    return max(0, state.remainingSeconds)
}

private func taktFormatTime(_ sec: Int) -> String {
    TaktTimeDisplay.clock(seconds: sec)
}

private struct TaktIslandPauseButton: View {
    let isPaused: Bool
    var fillsWidth = false
    var iconOnly = false

    var body: some View {
        Group {
            if isPaused {
                Button(intent: TaktResumeTalkIntent()) {
                    label(title: "Resume", systemImage: "play.fill")
                }
            } else {
                Button(intent: TaktPauseTalkIntent()) {
                    label(title: "Pause", systemImage: "pause.fill")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPaused ? "Resume talk" : "Pause talk")
    }

    @ViewBuilder
    private func label(title: String, systemImage: String) -> some View {
        if iconOnly {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(
                    Circle()
                        .fill(isPaused ? Color.orange.opacity(0.95) : taktIslandAccent)
                )
        } else {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .background(
                    Capsule(style: .continuous)
                        .fill(isPaused ? Color.orange.opacity(0.9) : taktIslandAccent)
                )
        }
    }
}

private struct TaktIslandProgressBar: View {
    let state: TaktTimerAttributes.ContentState
    var isStale = false

    var body: some View {
        Group {
            if state.segmentDurationSeconds > 0 {
                if shouldFreezeTimer(state, isStale: isStale) {
                    ProgressView(value: frozenProgress)
                        .tint(state.isPaused ? Color.orange : taktIslandAccent)
                } else {
                    ProgressView(
                        timerInterval: segmentInterval,
                        countsDown: false,
                        label: { EmptyView() },
                        currentValueLabel: { EmptyView() }
                    )
                    .tint(taktIslandAccent)
                }
            }
        }
        .labelsHidden()
        .progressViewStyle(.linear)
        .frame(maxWidth: .infinity)
        .frame(height: 4)
    }

    private var frozenProgress: Double {
        TaktTimeDisplay.progress(
            remaining: TimeInterval(frozenRemainingSeconds(state, isStale: isStale)),
            duration: TimeInterval(state.segmentDurationSeconds)
        )
    }

    private var segmentInterval: ClosedRange<Date> {
        TaktTimeDisplay.countdownInterval(
            endDate: state.segmentEndDate,
            durationSeconds: state.segmentDurationSeconds,
            remainingSeconds: state.remainingSeconds
        )
    }
}

private struct TaktLiveActivityLockView: View {
    let state: TaktTimerAttributes.ContentState
    let presetName: String

    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.segmentTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(presetName)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(state.isPaused ? "Paused" : segmentBadge(state))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state.isPaused ? Color.orange : taktIslandAccent)
                }
                Spacer(minLength: 0)
                islandTimerText(state, isStale: isStale)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(state.isPaused ? Color.orange : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            TaktIslandProgressBar(state: state, isStale: isStale)
            TaktIslandPauseButton(isPaused: state.isPaused, fillsWidth: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(taktIslandBackground)
        .activitySystemActionForegroundColor(.white)
    }
}
