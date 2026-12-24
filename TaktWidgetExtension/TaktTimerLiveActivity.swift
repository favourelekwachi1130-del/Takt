import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let taktIslandAccent = Color(red: 0.93, green: 0.48, blue: 0.14)
private let taktIslandBackground = Color(red: 0.09, green: 0.08, blue: 0.07)

struct TaktTimerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaktTimerAttributes.self) { context in
            TaktLiveActivityLockView(state: context.state, presetName: context.attributes.presetName)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("TAKT")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(taktIslandAccent)
                        .tracking(0.6)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(segmentBadge(context.state))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    islandTimerText(context.state)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(context.state.segmentTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(context.attributes.presetName)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            TaktIslandPauseButton(isPaused: context.state.isPaused)
                                .fixedSize()
                        }
                        TaktIslandProgressBar(state: context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
            } compactTrailing: {
                islandTimerText(context.state)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 40, alignment: .trailing)
            } minimal: {
                islandTimerText(context.state)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(taktIslandAccent)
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

/// Counts down from `segmentEndDate` between app pushes, then holds at 0:00. Static when paused.
@ViewBuilder
private func islandTimerText(_ state: TaktTimerAttributes.ContentState) -> some View {
    if state.isPaused || state.remainingSeconds <= 0 {
        Text(taktFormatTime(state.isPaused ? state.remainingSeconds : 0))
    } else {
        Text(
            timerInterval: TaktTimeDisplay.countdownInterval(
                endDate: state.segmentEndDate,
                durationSeconds: state.segmentDurationSeconds,
                remainingSeconds: state.remainingSeconds
            ),
            countsDown: true,
            showsHours: false
        )
    }
}

private func taktFormatTime(_ sec: Int) -> String {
    TaktTimeDisplay.clock(seconds: sec)
}

private struct TaktIslandPauseButton: View {
    let isPaused: Bool
    var fillsWidth = false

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
    }

    private func label(title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(
                Capsule(style: .continuous)
                    .fill(isPaused ? Color.orange.opacity(0.9) : taktIslandAccent)
            )
    }
}

private struct TaktIslandProgressBar: View {
    let state: TaktTimerAttributes.ContentState

    var body: some View {
        Group {
            if state.segmentDurationSeconds > 0 {
                if state.isPaused {
                    ProgressView(value: pausedProgress)
                        .tint(taktIslandAccent)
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

    private var pausedProgress: Double {
        TaktTimeDisplay.progress(
            remaining: TimeInterval(state.remainingSeconds),
            duration: TimeInterval(state.segmentDurationSeconds)
        )
    }

    private var segmentInterval: ClosedRange<Date> {
        let duration = TimeInterval(max(state.segmentDurationSeconds, 1))
        let start = state.segmentEndDate.addingTimeInterval(-duration)
        return start...max(state.segmentEndDate, start.addingTimeInterval(1))
    }
}

private struct TaktLiveActivityLockView: View {
    let state: TaktTimerAttributes.ContentState
    let presetName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TAKT")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(taktIslandAccent)
                        .tracking(0.8)
                    Text(presetName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(state.segmentTitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    islandTimerText(state)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(state.isPaused ? Color.orange : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(state.isPaused ? "Paused" : segmentBadge(state))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state.isPaused ? Color.orange : taktIslandAccent)
                }
            }
            TaktIslandProgressBar(state: state)
            TaktIslandPauseButton(isPaused: state.isPaused, fillsWidth: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(taktIslandBackground)
        .activitySystemActionForegroundColor(.white)
    }
}
