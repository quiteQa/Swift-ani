import UIKit

/// Controls interface orientation lock and smooth scene rotation for fullscreen video playback.
@MainActor
enum OrientationController {
    private static var unlockTask: Task<Void, Never>?

    static func setFullscreen(_ fullscreen: Bool, in windowScene: UIWindowScene? = nil) {
        unlockTask?.cancel()
        unlockTask = nil

        guard UIDevice.current.userInterfaceIdiom != .pad else {
            AppDelegate.orientationLock = nil
            return
        }

        let scene = windowScene
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }

        if fullscreen {
            AppDelegate.orientationLock = .landscape
            scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()

            let targetOrientation: UIInterfaceOrientationMask
            if let current = scene?.interfaceOrientation, current == .landscapeLeft {
                targetOrientation = .landscapeLeft
            } else {
                targetOrientation = .landscapeRight
            }

            let geometryPreferences = UIWindowScene.GeometryPreferences.iOS(
                interfaceOrientations: targetOrientation
            )
            scene?.requestGeometryUpdate(geometryPreferences) { error in
                NSLog("Scene geometry update (landscape) failed: %@", error.localizedDescription)
            }
        } else {
            let isCurrentlyLandscape = scene?.interfaceOrientation.isLandscape == true
            guard isCurrentlyLandscape || AppDelegate.orientationLock != nil else {
                return
            }
            AppDelegate.orientationLock = .portrait
            scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()

            let geometryPreferences = UIWindowScene.GeometryPreferences.iOS(
                interfaceOrientations: .portrait
            )
            scene?.requestGeometryUpdate(geometryPreferences) { error in
                NSLog("Scene geometry update (portrait) failed: %@", error.localizedDescription)
            }

            unlockTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                AppDelegate.orientationLock = nil
                scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}
