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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TAKT")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(taktIslandAccent)
                            .tracking(0.8)
                        Text(context.attributes.presetName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(segmentBadge(context.state))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
                        talkTimerText(context.state)
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    islandTimerText(context.state)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(context.state.segmentTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            TaktIslandPauseButton(isPaused: context.state.isPaused)
                        }
                        TaktIslandProgressBar(state: context.state)
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : taktIslandAccent)
            } compactTrailing: {
                islandTimerText(context.state)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
            } minimal: {
                islandTimerText(context.state)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(taktIslandAccent)
                    .minimumScaleFactor(0.7)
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

/// Uses `Text(_, style: .timer)` while running so the Island tracks wall time between app pushes; static when paused.
@ViewBuilder
private func islandTimerText(_ state: TaktTimerAttributes.ContentState) -> some View {
    if state.isPaused {
        Text(taktFormatTime(state.remainingSeconds))
    } else {
        Text(state.segmentEndDate, style: .timer)
    }
}

@ViewBuilder
private func talkTimerText(_ state: TaktTimerAttributes.ContentState) -> some View {
    if state.isPaused {
        Text(taktFormatTime(state.talkRemainingSeconds))
    } else {
        Text(state.talkEndDate, style: .timer)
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
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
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
                        countsDown: false
                    )
                    .tint(taktIslandAccent)
                }
            }
        }
        .progressViewStyle(.linear)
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
        return start...state.segmentEndDate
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
                    Text(state.segmentTitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    islandTimerText(state)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(state.isPaused ? Color.orange : .white)
                    Text(state.isPaused ? "Paused" : segmentBadge(state))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state.isPaused ? Color.orange : taktIslandAccent)
                }
            }
            TaktIslandProgressBar(state: state)
            HStack {
                Text("Talk remaining")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                talkTimerText(state)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
            }
            TaktIslandPauseButton(isPaused: state.isPaused, fillsWidth: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(taktIslandBackground)
        .activitySystemActionForegroundColor(.white)
    }
}
