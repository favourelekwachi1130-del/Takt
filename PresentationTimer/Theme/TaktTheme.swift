import SwiftUI

/// Visual language: user-chosen accent on quiet, solid surfaces. One primary action per screen.
enum TaktTheme {
    static let cardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 14
    static let controlHeight: CGFloat = 50

    static var accent: Color { TaktAccentPalette.resolved().primary }

    /// Secondary accent for icons and emphasis where `accent` is already used nearby.
    static var accentSecondary: Color { TaktAccentPalette.resolved().secondary }

    /// Solid fills for primary buttons, icons, and recap affordances.
    static var primaryFill: Color { accent }

    /// Flat hero-style panel for **exported** recap images (no material).
    static var heroShareCardFill: Color { TaktAccentPalette.resolved().heroShareCardFill }

    static func background(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.07, green: 0.06, blue: 0.06)
            : Color(red: 0.97, green: 0.96, blue: 0.95)
    }

    /// Root backdrop: a nearly flat field. Accent lives on controls, not the wallpaper.
    @ViewBuilder
    static func rootBackdrop(for colorScheme: ColorScheme) -> some View {
        ZStack {
            background(for: colorScheme)
            LinearGradient(
                colors: [
                    accent.opacity(colorScheme == .dark ? 0.05 : 0.03),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.28)
            )
        }
    }

    static func cardBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.12, green: 0.11, blue: 0.10)
            : Color.white
    }

    static func cardBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
    }

    static func secondaryLabel(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.55)
            : Color.black.opacity(0.45)
    }

    static func iconNeutral(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.48) : Color.black.opacity(0.38)
    }

    /// Live timer ring: steady, pacing zone, final segment — distinct solids per palette.
    enum SessionRingPhase: Sendable {
        case steady
        case pacing
        case finalStretch
    }

    static func sessionRingColor(for phase: SessionRingPhase) -> Color {
        let p = TaktAccentPalette.resolved()
        switch phase {
        case .steady:
            return p.primary
        case .pacing:
            return p.ringPacing
        case .finalStretch:
            return p.ringDeep
        }
    }
}

extension TaktTheme {
    static func sessionRingPhase(engine: TimerEngine, preset: Preset) -> SessionRingPhase {
        let segments = engine.segments
        guard !segments.isEmpty else { return .steady }
        let count = segments.count
        let idx = engine.currentSegmentIndex
        if idx >= count - 1 { return .finalStretch }
        let dur = engine.currentSegmentDuration
        guard dur > 0 else { return .steady }
        let elapsed = engine.elapsedInCurrentSegment
        if elapsed >= engine.secondCueFraction * dur {
            return .finalStretch
        }
        if elapsed >= engine.firstCueFraction * dur {
            return .pacing
        }
        return .steady
    }
}

// MARK: - Card depth

enum TaktCardElevation: Hashable {
    case low
    case mid
    case high
}

struct TaktCardModifier: ViewModifier {
    var elevation: TaktCardElevation = .mid
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                    .fill(TaktTheme.cardBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: TaktTheme.cardRadius, style: .continuous)
                            .stroke(TaktTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )
            )
    }
}

extension View {
    func taktCardStyle(elevation: TaktCardElevation = .mid) -> some View {
        modifier(TaktCardModifier(elevation: elevation))
    }

    func taktScreenBackground() -> some View {
        modifier(TaktScreenBackgroundModifier())
    }
}

private struct TaktScreenBackgroundModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                TaktTheme.rootBackdrop(for: colorScheme)
                    .ignoresSafeArea()
            )
    }
}

// MARK: - Buttons

struct TaktPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: TaktTheme.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: TaktTheme.controlRadius, style: .continuous)
                    .fill(TaktTheme.primaryFill)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct TaktSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            .background(TaktTheme.cardBackground(for: colorScheme))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
