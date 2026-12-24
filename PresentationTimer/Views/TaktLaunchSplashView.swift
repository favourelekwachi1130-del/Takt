import SwiftUI
import UIKit

/// Launch overlay: ambient drift, soft wordmark, settling bar (loading gate), then handoff.
struct TaktLaunchSplashView: View {
    var onFinished: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var contentVisible = false
    @State private var sessionStart = Date()

    /// How long the settling bar runs — also minimum time before dismiss (luxury pacing).
    private var settlingSeconds: Double { reduceMotion ? 0.42 : 1.34 }

    var body: some View {
        ZStack {
            TaktSplashAmbientView()

            VStack(spacing: 32) {
                wordmarkBlock
                    .opacity(contentVisible ? 1 : 0)
                    .offset(y: contentVisible ? 0 : 10)

                settlingBar
                    .opacity(contentVisible ? 1 : 0)
            }
            .padding(.horizontal, 36)
        }
        .onAppear {
            sessionStart = Date()
        }
        .task {
            await runLaunchGate()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Takt")
    }

    private func runLaunchGate() async {
        if reduceMotion {
            contentVisible = true
        } else {
            withAnimation(.easeOut(duration: 0.7)) {
                contentVisible = true
            }
        }

        let ms = UInt64(settlingSeconds * 1_000)
        try? await Task.sleep(for: .milliseconds(ms))

        // One frame of yield so the main hierarchy has begun layout under the overlay.
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 40))

        await MainActor.run {
            onFinished()
        }
    }

    @ViewBuilder
    private var wordmarkBlock: some View {
        wordmarkCore
    }

    @ViewBuilder
    private var wordmarkCore: some View {
        if let uiImage = UIImage(named: "TaktWordmark"), uiImage.size.width > 1 {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 220, maxHeight: 60)
        } else {
            textWordmark
        }
    }

    private var textWordmark: some View {
        Text("Takt")
            .font(.system(size: 44, weight: .semibold))
            .tracking(-0.8)
            .foregroundStyle(TaktTheme.accent)
    }

    private var settlingBar: some View {
        Group {
            if reduceMotion {
                Capsule()
                    .fill(TaktTheme.accent.opacity(0.4))
                    .frame(width: 96, height: 4)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 40.0, paused: false)) { context in
                    let elapsed = context.date.timeIntervalSince(sessionStart)
                    let p = min(1.0, elapsed / settlingSeconds)

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                            .frame(width: 120, height: 4)

                        Capsule()
                            .fill(TaktTheme.accent)
                            .frame(width: max(8, 120 * p), height: 4)
                    }
                    .animation(.easeInOut(duration: 0.12), value: p)
                }
            }
        }
    }
}

#Preview {
    TaktLaunchSplashView(onFinished: {})
}
