import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let taktIslandBackground = Color(red: 0.09, green: 0.08, blue: 0.07)
private let taktIslandLightBackground = Color(red: 0.96, green: 0.95, blue: 0.93)

struct TaktTimerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaktTimerAttributes.self) { context in
            TaktLiveActivityLockView(
                state: context.state,
                presetName: context.attributes.presetName,
                isStale: context.isStale
            )
            .widgetURL(TaktLiveSessionURL.talk)
        } dynamicIsland: { context in
            let accent = taktIslandAccent(context.state.accentPaletteRaw)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(alignment: .center, spacing: 8) {
                        TaktIslandExpandedMark(paletteRaw: context.state.accentPaletteRaw, size: TaktIslandCraft.expandedMarkSize)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.state.segmentTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(context.state.isPaused ? "Paused" : segmentBadge(context.state))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(context.state.isPaused ? Color.orange : accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TaktIslandPauseButton(
                        isPaused: context.state.isPaused,
                        iconOnly: true,
                        accent: accent
                    )
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    islandTimerText(context.state, isStale: context.isStale)
                        .font(.system(size: 28, weight: .semibold))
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
                        TaktIslandProgressBar(state: context.state, isStale: context.isStale, accent: accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                TaktIslandCompactMark(paletteRaw: context.state.accentPaletteRaw)
            } compactTrailing: {
                islandTimerText(context.state, isStale: context.isStale)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                TaktIslandMinimalMark(paletteRaw: context.state.accentPaletteRaw)
            }
            .keylineTint(accent)
            .widgetURL(TaktLiveSessionURL.talk)
        }
    }
}

struct TaktMeetingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaktMeetingAttributes.self) { context in
            TaktMeetingLiveActivityLockView(
                title: context.state.title.isEmpty ? context.attributes.meetingTitle : context.state.title,
                state: context.state,
                paletteRaw: context.state.accentPaletteRaw
            )
            .widgetURL(TaktLiveSessionURL.meeting)
        } dynamicIsland: { context in
            let accent = taktIslandAccent(context.state.accentPaletteRaw)
            let title = context.state.title.isEmpty ? context.attributes.meetingTitle : context.state.title
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(alignment: .center, spacing: 8) {
                        TaktIslandExpandedMark(paletteRaw: context.state.accentPaletteRaw, size: TaktIslandCraft.expandedMarkSize)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Listening")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(title)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("On this iPhone")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    meetingElapsedText(context.state)
                        .font(.system(size: 28, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("Meeting audio stays on this iPhone.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                TaktIslandCompactMark(paletteRaw: context.state.accentPaletteRaw)
            } compactTrailing: {
                meetingElapsedText(context.state)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                TaktIslandMinimalMark(paletteRaw: context.state.accentPaletteRaw)
            }
            .keylineTint(accent)
            .widgetURL(TaktLiveSessionURL.meeting)
        }
    }
}

/// Compact leading mark, sized for the 36.67 pt Island slot and limited-width landscape.
private struct TaktIslandCompactMark: View {
    var paletteRaw: String

    var body: some View {
        TaktIslandWidthAwareMark(
            paletteRaw: paletteRaw,
            regularSize: TaktIslandCraft.compactMarkSize,
            limitedSize: TaktIslandCraft.limitedMarkSize
        )
    }
}

private struct TaktIslandMinimalMark: View {
    var paletteRaw: String

    var body: some View {
        TaktIslandWidthAwareMark(
            paletteRaw: paletteRaw,
            regularSize: TaktIslandCraft.minimalMarkSize,
            limitedSize: TaktIslandCraft.limitedMarkSize
        )
    }
}

/// `isDynamicIslandLimitedInWidth` is iOS 27+. Older systems keep the regular mark size.
private struct TaktIslandWidthAwareMark: View {
    var paletteRaw: String
    var regularSize: CGFloat
    var limitedSize: CGFloat

    var body: some View {
        if #available(iOS 27.0, *) {
            TaktIslandLimitedWidthMark(
                paletteRaw: paletteRaw,
                regularSize: regularSize,
                limitedSize: limitedSize
            )
        } else {
            TaktIslandLogo(
                paletteRaw: paletteRaw,
                size: regularSize,
                forceDarkBars: true
            )
        }
    }
}

@available(iOS 27.0, *)
private struct TaktIslandLimitedWidthMark: View {
    var paletteRaw: String
    var regularSize: CGFloat
    var limitedSize: CGFloat
    @Environment(\.isDynamicIslandLimitedInWidth) private var limitedWidth

    var body: some View {
        TaktIslandLogo(
            paletteRaw: paletteRaw,
            size: limitedWidth ? limitedSize : regularSize,
            forceDarkBars: true
        )
    }
}

/// Three-bar Takt mark. Template + tint follow system accent; Light/Dark assets keep the bars visible.
private struct TaktIslandLogo: View {
    var paletteRaw: String
    var size: CGFloat = 20
    var forceDarkBars = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            if renderingMode == .fullColor {
                ZStack {
                    Image("TaktMarkBars")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                    Image("TaktMarkAccent")
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .foregroundStyle(taktIslandAccent(paletteRaw))
                        .widgetAccentable()
                }
            } else {
                Image("TaktMarkTemplate")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .widgetAccentable()
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: size, height: size, alignment: .center)
        .environment(\.colorScheme, forceDarkBars ? .dark : colorScheme)
        .accessibilityLabel("Takt")
    }
}

/// Expanded Island identity: the Takt mark is already present as the Island opens,
/// then settles into a microphone. Both layers stay mounted so the change is a
/// continuous crossfade, not a delayed swap. A true vector morph is not available
/// in Live Activities, and repeating `symbolEffect` animations are ignored.
private struct TaktIslandExpandedMark: View {
    var paletteRaw: String
    var size: CGFloat = TaktIslandCraft.expandedMarkSize

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var convertedToMic = false
    @State private var conversionID = 0
    /// Live Activities ignore `Transaction`, so collapse snaps the mark back by clearing animation.
    @State private var animateConversion = true

    var body: some View {
        ZStack {
            TaktIslandLogo(paletteRaw: paletteRaw, size: size, forceDarkBars: true)
                .opacity(convertedToMic ? 0 : 1)
                .scaleEffect(convertedToMic ? TaktIslandCraft.conversionScale : 1)
                .accessibilityHidden(convertedToMic)
            Image(systemName: "mic.fill")
                .font(.system(size: size * 0.72, weight: .semibold))
                .foregroundStyle(taktIslandAccent(paletteRaw))
                .widgetAccentable()
                .opacity(convertedToMic ? 1 : 0)
                .scaleEffect(convertedToMic ? 1 : TaktIslandCraft.conversionScale)
                .accessibilityHidden(!convertedToMic)
                .accessibilityLabel("Recording")
        }
        .frame(width: size, height: size)
        .animation(conversionAnimation, value: convertedToMic)
        .onAppear(perform: startConversion)
        .onDisappear(perform: restoreMark)
    }

    private var skipsMotion: Bool {
        isLuminanceReduced || reduceMotion
    }

    private var conversionAnimation: Animation? {
        (skipsMotion || !animateConversion) ? nil : .timingCurve(0.22, 0.08, 0.16, 1.0, duration: TaktIslandCraft.conversionDuration)
    }

    private func startConversion() {
        conversionID += 1
        let id = conversionID
        animateConversion = false
        convertedToMic = false
        if skipsMotion {
            convertedToMic = true
            return
        }
        animateConversion = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(TaktIslandCraft.conversionHoldMilliseconds))
            guard id == conversionID else { return }
            convertedToMic = true
        }
    }

    /// Collapse restores the mark immediately so the next expand starts from the same object.
    private func restoreMark() {
        conversionID += 1
        animateConversion = false
        convertedToMic = false
    }
}

/// Palette colors for the Island. Tangerine reads `TaktAccent`, which already has Light/Dark appearances.
private func taktIslandAccent(_ paletteRaw: String) -> Color {
    switch paletteRaw {
    case "coral":
        return Color(red: 0.96, green: 0.36, blue: 0.31)
    case "mint":
        return Color(red: 0.15, green: 0.78, blue: 0.56)
    case "sky":
        return Color(red: 0.22, green: 0.52, blue: 0.98)
    case "violet":
        return Color(red: 0.55, green: 0.38, blue: 0.98)
    case "rose":
        return Color(red: 0.98, green: 0.32, blue: 0.52)
    default:
        return Color("TaktAccent")
    }
}

private func segmentBadge(_ state: TaktTimerAttributes.ContentState) -> String {
    let count = max(state.segmentCount, 1)
    let index = min(max(state.segmentIndex, 0), count - 1) + 1
    return "\(index) of \(count)"
}

/// Running talks count down from the recorded segment end so a missed push cannot
/// freeze the Island. The closed interval holds 0:00 instead of jumping back to
/// the full duration after the segment finishes.
@ViewBuilder
private func islandTimerText(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> some View {
    let remaining = frozenRemainingSeconds(state, isStale: isStale)
    if state.isPaused || remaining <= 0 {
        Text(taktFormatTime(remaining))
            .contentTransition(.numericText(countsDown: true))
    } else {
        Text(
            timerInterval: TaktTimeDisplay.countdownInterval(
                endDate: state.segmentEndDate,
                durationSeconds: state.segmentDurationSeconds,
                remainingSeconds: remaining
            ),
            pauseTime: state.segmentEndDate,
            countsDown: true,
            showsHours: false
        )
        .contentTransition(.numericText(countsDown: true))
    }
}

@ViewBuilder
private func meetingElapsedText(_ state: TaktMeetingAttributes.ContentState) -> some View {
    Text(
        timerInterval: TaktTimeDisplay.countUpInterval(startedAt: state.startedAt),
        countsDown: false,
        showsHours: true
    )
    .contentTransition(.numericText())
}

private func frozenRemainingSeconds(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> Int {
    _ = isStale
    return TaktTimeDisplay.islandTalkRemainingSeconds(
        isPaused: state.isPaused,
        remainingSeconds: state.remainingSeconds,
        segmentEndDate: state.segmentEndDate,
        now: .now
    )
}

private func taktFormatTime(_ sec: Int) -> String {
    TaktTimeDisplay.clock(seconds: sec)
}

private struct TaktIslandPauseButton: View {
    let isPaused: Bool
    var fillsWidth = false
    var iconOnly = false
    var accent: Color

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
                        .fill(isPaused ? Color.orange.opacity(0.95) : accent)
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
                        .fill(isPaused ? Color.orange.opacity(0.9) : accent)
                )
        }
    }
}

private struct TaktIslandProgressBar: View {
    let state: TaktTimerAttributes.ContentState
    var isStale = false
    var accent: Color

    var body: some View {
        Group {
            if state.segmentDurationSeconds > 0 {
                if state.isPaused || frozenRemainingSeconds(state, isStale: isStale) <= 0 {
                    ProgressView(value: frozenProgress)
                        .tint(state.isPaused ? Color.orange : accent)
                } else {
                    ProgressView(
                        timerInterval: TaktTimeDisplay.countdownInterval(
                            endDate: state.segmentEndDate,
                            durationSeconds: state.segmentDurationSeconds,
                            remainingSeconds: state.remainingSeconds
                        ),
                        countsDown: true
                    )
                    .tint(accent)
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
}

private struct TaktLiveActivityLockView: View {
    let state: TaktTimerAttributes.ContentState
    let presetName: String

    var isStale = false

    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { taktIslandAccent(state.accentPaletteRaw) }
    private var isLight: Bool { colorScheme == .light }
    private var primaryText: Color { isLight ? Color.black : Color.white }
    private var secondaryText: Color { isLight ? Color.black.opacity(0.62) : Color.white.opacity(0.7) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                TaktIslandLogo(paletteRaw: state.accentPaletteRaw, size: TaktIslandCraft.lockMarkSize, forceDarkBars: !isLight)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.segmentTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(presetName)
                        .font(.subheadline)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(state.isPaused ? "Paused" : segmentBadge(state))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state.isPaused ? Color.orange : accent)
                }
                Spacer(minLength: 0)
                islandTimerText(state, isStale: isStale)
                    .font(.system(size: 36, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(state.isPaused ? Color.orange : primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            TaktIslandProgressBar(state: state, isStale: isStale, accent: accent)
            TaktIslandPauseButton(isPaused: state.isPaused, fillsWidth: true, accent: accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(isLight ? taktIslandLightBackground : taktIslandBackground)
        .activitySystemActionForegroundColor(primaryText)
    }
}

private struct TaktMeetingLiveActivityLockView: View {
    let title: String
    let state: TaktMeetingAttributes.ContentState
    let paletteRaw: String

    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { taktIslandAccent(paletteRaw) }
    private var isLight: Bool { colorScheme == .light }
    private var primaryText: Color { isLight ? Color.black : Color.white }
    private var secondaryText: Color { isLight ? Color.black.opacity(0.62) : Color.white.opacity(0.7) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TaktIslandLogo(paletteRaw: paletteRaw, size: TaktIslandCraft.lockMarkSize, forceDarkBars: !isLight)
            VStack(alignment: .leading, spacing: 3) {
                Text("Listening")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("On this iPhone")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
            }
            Spacer(minLength: 0)
            meetingElapsedText(state)
                .font(.system(size: 36, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(isLight ? taktIslandLightBackground : taktIslandBackground)
        .activitySystemActionForegroundColor(primaryText)
    }
}
