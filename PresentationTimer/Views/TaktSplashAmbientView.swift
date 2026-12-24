import SwiftUI

/// Quiet launch field behind the wordmark.
struct TaktSplashAmbientView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color("TaktLaunchBackground").ignoresSafeArea()
            TaktTheme.accent.opacity(colorScheme == .dark ? 0.05 : 0.03)
                .ignoresSafeArea()
        }
    }
}

#Preview {
    TaktSplashAmbientView()
}
