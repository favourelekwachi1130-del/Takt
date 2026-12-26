import SwiftUI

/// Floats the mini timer in a **top** or **bottom** band so it never covers the middle of the tab content
/// or the **tab bar** (Talks / Plans / Meetings).
struct DraggableFloatingMiniBar: View {
    let presetName: String
    let remainingLabel: String
    let segmentLabel: String
    let ringPhase: TaktTheme.SessionRingPhase
    let isPaused: Bool
    let isCompleted: Bool
    var isIdleEngine: Bool = false
    let extraBottomLift: CGFloat
    let onOpen: () -> Void

    @AppStorage(TaktUserSettings.miniBarBandKey) private var bandRaw = "bottom"
    @AppStorage(TaktUserSettings.miniBarNormXKey) private var normX = 0.5
    @AppStorage(TaktUserSettings.miniBarNormYKey) private var normY = 0.35

    @State private var dragTranslation: CGSize = .zero
    @State private var barSize: CGSize = CGSize(width: 320, height: 72)

    private let marginH: CGFloat = 16
    private let tapMaxDistance: CGFloat = 14
    private let approxBarHeight: CGFloat = 72
    /// Minimum gap between the mini bar’s bottom edge and the top of the tab bar.
    private let clearanceAboveTabBar: CGFloat = 20
    /// Extra height allowance for shadow / rounding so clamping is conservative.
    private let barVerticalSlop: CGFloat = 8

    var body: some View {
        TaktVerticalBarReader { verticalBar in
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let reserved = TaktDuoChrome.reservedFrames(in: geo)
                let chrome = TaktWindowLayout.miniBarChrome(
                    safe: .init(
                        top: geo.safeAreaInsets.top,
                        leading: geo.safeAreaInsets.leading,
                        bottom: geo.safeAreaInsets.bottom,
                        trailing: geo.safeAreaInsets.trailing
                    ),
                    verticalBar: verticalBar
                )
                let metrics = layoutMetrics(width: w, height: h, chrome: chrome)
                let settled = settledCenter(metrics: metrics, width: w, height: h)
                let raw = CGPoint(x: settled.x + dragTranslation.width, y: settled.y + dragTranslation.height)
                let barW = min(max(120, w - chrome.leading - chrome.trailing - marginH * 2), max(200, barSize.width))
                let effectiveBarH = max(barSize.height, approxBarHeight) + barVerticalSlop
                let clamped = clampCenter(raw, metrics: metrics, barW: barW, barH: effectiveBarH, width: w)
                let live = avoidedCenter(
                    clamped,
                    barW: barW,
                    barH: effectiveBarH,
                    width: w,
                    height: h,
                    divisions: reserved.divisions,
                    occlusions: reserved.occlusions
                )

                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(width: w, height: h)
                        .allowsHitTesting(false)

                    MiniTimerBar(
                        presetName: presetName,
                        remainingLabel: remainingLabel,
                        segmentLabel: segmentLabel,
                        ringPhase: ringPhase,
                        isPaused: isPaused,
                        isCompleted: isCompleted,
                        isIdleEngine: isIdleEngine
                    )
                    .background(
                        GeometryReader { g in
                            Color.clear.preference(key: MiniBarSizePreference.self, value: g.size)
                        }
                    )
                    .onPreferenceChange(MiniBarSizePreference.self) { barSize = $0 }
                    .frame(width: barW, alignment: .center)
                    .position(x: live.x, y: live.y)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                dragTranslation = value.translation
                            }
                            .onEnded { value in
                                let dist = hypot(value.translation.width, value.translation.height)
                                if dist < tapMaxDistance {
                                    onOpen()
                                } else {
                                    commitDrag(
                                        settledCenter: settled,
                                        metrics: metrics,
                                        width: w,
                                        height: h,
                                        effectiveBarH: effectiveBarH
                                    )
                                }
                                dragTranslation = .zero
                            }
                    )
                    .allowsHitTesting(true)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default) { onOpen() }
                }
            }
            .ignoresSafeArea()
        }
    }

    private var accessibilityLabel: String {
        if isCompleted { return "Talk finished. Open to review." }
        return "Live timer, \(remainingLabel) left. Drag along the top or bottom; it stays clear of the tab bar and the fold. Tap to open full screen."
    }

    private func layoutMetrics(width w: CGFloat, height h: CGFloat, chrome: TaktWindowLayout.Insets) -> MiniBarBandMetrics {
        let lift = extraBottomLift
        let barH = max(barSize.height, approxBarHeight) + barVerticalSlop

        // Lowest allowed center Y: mini bar bottom sits above the bottom chrome.
        let tabBarTopY = h - chrome.bottom
        let bottomCenterMax = tabBarTopY - clearanceAboveTabBar - barH / 2 - lift
        let bottomCenterMin = bottomCenterMax - 88
        let bottomBand = (minY: min(bottomCenterMin, bottomCenterMax), maxY: max(bottomCenterMin, bottomCenterMax))

        let topInnerY = chrome.top + 12 + barH / 2
        let topOuterY = chrome.top + 100 + barH / 2
        let topBand = (minY: min(topInnerY, topOuterY), maxY: max(topInnerY, topOuterY))

        return MiniBarBandMetrics(
            bottomBand: bottomBand,
            topBand: topBand,
            marginLeading: chrome.leading + marginH,
            marginTrailing: chrome.trailing + marginH
        )
    }

    private func settledCenter(metrics: MiniBarBandMetrics, width w: CGFloat, height h: CGFloat) -> CGPoint {
        let range = bandRaw == "top" ? metrics.topBand : metrics.bottomBand
        let usable = max(1, w - metrics.marginLeading - metrics.marginTrailing)
        let x = metrics.marginLeading + CGFloat(normX) * usable
        let y = range.minY + CGFloat(normY) * (range.maxY - range.minY)
        let barW = min(max(120, usable), max(200, barSize.width))
        let effectiveBarH = max(barSize.height, approxBarHeight) + barVerticalSlop
        return clampCenter(CGPoint(x: x, y: y), metrics: metrics, barW: barW, barH: effectiveBarH, width: w)
    }

    /// Keeps the bar in the top or bottom strip only; never over the tab bar or the middle of the screen.
    private func clampCenter(_ p: CGPoint, metrics: MiniBarBandMetrics, barW: CGFloat, barH: CGFloat, width w: CGFloat) -> CGPoint {
        let halfW = barW / 2
        let x = min(max(p.x, metrics.marginLeading + halfW), w - metrics.marginTrailing - halfW)
        var y = p.y

        let t = metrics.topBand
        let b = metrics.bottomBand

        if y <= t.maxY {
            y = min(max(y, t.minY), t.maxY)
        } else if y >= b.minY {
            y = min(max(y, b.minY), b.maxY)
        } else {
            let mid = (t.maxY + b.minY) / 2
            y = y < mid ? t.maxY : b.minY
        }
        return CGPoint(x: x, y: y)
    }

    private func commitDrag(
        settledCenter: CGPoint,
        metrics: MiniBarBandMetrics,
        width w: CGFloat,
        height h: CGFloat,
        effectiveBarH: CGFloat
    ) {
        let usable = max(1, w - metrics.marginLeading - metrics.marginTrailing)
        let endRaw = CGPoint(x: settledCenter.x + dragTranslation.width, y: settledCenter.y + dragTranslation.height)
        let end = clampCenter(
            endRaw,
            metrics: metrics,
            barW: min(max(120, usable), max(200, barSize.width)),
            barH: effectiveBarH,
            width: w
        )

        let mid = (metrics.topBand.maxY + metrics.bottomBand.minY) / 2
        let newIsTop = end.y < mid
        bandRaw = newIsTop ? "top" : "bottom"

        let range = newIsTop ? metrics.topBand : metrics.bottomBand
        let halfW = barSize.width / 2
        let clampedX = min(max(end.x, metrics.marginLeading + halfW), w - metrics.marginTrailing - halfW)
        let clampedY = min(max(end.y, range.minY), range.maxY)

        normX = Double((clampedX - metrics.marginLeading) / usable)
        normX = min(1, max(0, normX))

        let ny = Double((clampedY - range.minY) / max(1, range.maxY - range.minY))
        normY = min(1, max(0, ny))
    }

    private func avoidedCenter(
        _ center: CGPoint,
        barW: CGFloat,
        barH: CGFloat,
        width w: CGFloat,
        height h: CGFloat,
        divisions: [CGRect],
        occlusions: [CGRect]
    ) -> CGPoint {
        let frame = CGRect(x: center.x - barW / 2, y: center.y - barH / 2, width: barW, height: barH)
        let placed = TaktWindowLayout.frameAvoidingReservedRegions(
            frame,
            divisions: divisions,
            occlusions: occlusions,
            in: CGRect(x: 0, y: 0, width: w, height: h)
        )
        return CGPoint(x: placed.midX, y: placed.midY)
    }
}

private struct MiniBarBandMetrics {
    let bottomBand: (minY: CGFloat, maxY: CGFloat)
    let topBand: (minY: CGFloat, maxY: CGFloat)
    let marginLeading: CGFloat
    let marginTrailing: CGFloat
}

private struct MiniBarSizePreference: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: 320, height: 72)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}
