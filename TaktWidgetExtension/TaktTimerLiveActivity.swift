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
        } dynamicIsland: { context in
            let accent = taktIslandAccent(context.state.accentPaletteRaw)
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(alignment: .center, spacing: 8) {
                        TaktIslandExpandedMark(paletteRaw: context.state.accentPaletteRaw, size: 22)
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
                TaktIslandLogo(paletteRaw: context.state.accentPaletteRaw, size: 20, forceDarkBars: true)
            } compactTrailing: {
                islandTimerText(context.state, isStale: context.isStale)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(context.state.isPaused ? Color.orange : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                TaktIslandLogo(paletteRaw: context.state.accentPaletteRaw, size: 18, forceDarkBars: true)
            }
            .keylineTint(accent)
        }
    }
}

struct TaktMeetingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaktMeetingAttributes.self) { context in
            TaktMeetingLiveActivityLockView(
                title: context.state.title.isEmpty ? context.attributes.meetingTitle : context.state.title,
                elapsedSeconds: context.state.elapsedSeconds,
                paletteRaw: context.state.accentPaletteRaw
            )
        } dynamicIsland: { context in
            let accent = taktIslandAccent(context.state.accentPaletteRaw)
            let title = context.state.title.isEmpty ? context.attributes.meetingTitle : context.state.title
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(alignment: .center, spacing: 8) {
                        TaktIslandExpandedMark(paletteRaw: context.state.accentPaletteRaw, size: 22)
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
                    meetingElapsedText(context.state.elapsedSeconds)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    meetingElapsedText(context.state.elapsedSeconds)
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
                TaktIslandLogo(paletteRaw: context.state.accentPaletteRaw, size: 20, forceDarkBars: true)
            } compactTrailing: {
                meetingElapsedText(context.state.elapsedSeconds)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                TaktIslandLogo(paletteRaw: context.state.accentPaletteRaw, size: 18, forceDarkBars: true)
            }
            .keylineTint(accent)
        }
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
        .frame(width: size, height: size)
        .environment(\.colorScheme, forceDarkBars ? .dark : colorScheme)
        .accessibilityLabel("Takt")
    }
}

/// Expanded Island identity: start as the Takt mark, then convert to a microphone.
/// Live Activities can animate opacity/scale transitions for up to two seconds.
/// A true vector morph from the custom mark into `mic.fill` is not available, and
/// repeating `symbolEffect` animations are ignored, so this is a native crossfade.
private struct TaktIslandExpandedMark: View {
    var paletteRaw: String
    var size: CGFloat = 22

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var convertedToMic = false
    @State private var conversionID = 0

    var body: some View {
        ZStack {
            if convertedToMic {
                Image(systemName: "mic.fill")
                    .font(.system(size: size * 0.72, weight: .semibold))
                    .foregroundStyle(taktIslandAccent(paletteRaw))
                    .widgetAccentable()
                    .transition(.opacity.combined(with: .scale(scale: 0.72)))
                    .accessibilityLabel("Recording")
            } else {
                TaktIslandLogo(paletteRaw: paletteRaw, size: size, forceDarkBars: true)
                    .transition(.opacity.combined(with: .scale(scale: 0.72)))
            }
        }
        .frame(width: size, height: size)
        .animation(conversionAnimation, value: convertedToMic)
        .onAppear(perform: startConversion)
        .onDisappear {
            conversionID += 1
            convertedToMic = false
        }
    }

    private var conversionAnimation: Animation? {
        isLuminanceReduced ? nil : .easeInOut(duration: 0.45)
    }

    private func startConversion() {
        conversionID += 1
        let id = conversionID
        if isLuminanceReduced {
            convertedToMic = true
            return
        }
        convertedToMic = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard id == conversionID else { return }
            convertedToMic = true
        }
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

/// The Dynamic Island shows the remaining time Takt last pushed. It does not run
/// `timerInterval`, which can jump back to the full duration after a talk finishes.
@ViewBuilder
private func islandTimerText(_ state: TaktTimerAttributes.ContentState, isStale: Bool) -> some View {
    Text(taktFormatTime(frozenRemainingSeconds(state, isStale: isStale)))
}

private func meetingElapsedText(_ seconds: Int) -> Text {
    Text(taktFormatTime(max(0, seconds)))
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
                ProgressView(value: frozenProgress)
                    .tint(state.isPaused ? Color.orange : accent)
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
                TaktIslandLogo(paletteRaw: state.accentPaletteRaw, size: 28, forceDarkBars: !isLight)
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
    let elapsedSeconds: Int
    let paletteRaw: String

    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { taktIslandAccent(paletteRaw) }
    private var isLight: Bool { colorScheme == .light }
    private var primaryText: Color { isLight ? Color.black : Color.white }
    private var secondaryText: Color { isLight ? Color.black.opacity(0.62) : Color.white.opacity(0.7) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TaktIslandLogo(paletteRaw: paletteRaw, size: 28, forceDarkBars: !isLight)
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
            meetingElapsedText(elapsedSeconds)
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
