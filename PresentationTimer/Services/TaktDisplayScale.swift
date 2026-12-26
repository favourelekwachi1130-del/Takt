import UIKit

/// Pixel scale for share images. Reads the active window scene, not a stored screen.
enum TaktDisplayScale {
    @MainActor
    static var current: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let traitScale = scene?.traitCollection.displayScale ?? 0
        if traitScale > 0 {
            return traitScale
        }
        let screenScale = scene?.screen.scale ?? 0
        return screenScale > 0 ? screenScale : 2
    }
}
