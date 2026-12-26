import UIKit

/// Controls interface orientation lock and scene rotation for fullscreen video playback.
@MainActor
enum OrientationController {
    static func setFullscreen(_ fullscreen: Bool, in windowScene: UIWindowScene? = nil) {
        AppDelegate.orientationLock = fullscreen ? .landscape : nil

        let scene = windowScene
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }

        scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()

        let geometryPreferences = UIWindowScene.GeometryPreferences.iOS(
            interfaceOrientations: fullscreen ? .landscape : .portrait
        )
        scene?.requestGeometryUpdate(geometryPreferences) { error in
            NSLog("Scene geometry update failed: %@", error.localizedDescription)
        }
    }
}
