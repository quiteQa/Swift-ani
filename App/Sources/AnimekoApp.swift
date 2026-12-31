import AniCore
import AniDomain
import AVFoundation
import FeatureShell
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Non-nil when fullscreen playback locks supported interface orientations.
    static var orientationLock: UIInterfaceOrientationMask?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        configureAudioSession()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if let lock = Self.orientationLock {
            return lock
        }
        return UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
        } catch {
            NSLog("Failed to configure AVAudioSession playback category: %@", error.localizedDescription)
        }
    }
}

@main
struct AnimekoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let container: AppContainer

    init() {
        let live = AppContainer.makeLive()
        live.onSetFullscreenOrientation = { fullscreen in
            OrientationController.setFullscreen(fullscreen)
        }
        self.container = live
    }

    var body: some Scene {
        WindowGroup {
            RootShellView(container: container)
        }
    }
}
