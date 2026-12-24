import AVKit
import SwiftUI
import UIKit

/// Which way the app may turn. Portrait, except while a video is full screen (then landscape, either way).
@MainActor
enum Orientation {
    static var allowed: UIInterfaceOrientationMask = .portrait

    static func enterFullScreen() { set(.landscape, turnTo: .landscapeRight) }
    static func leaveFullScreen() {
        guard allowed != .portrait else { return }
        set(.portrait, turnTo: .portrait)
    }

    private static func set(_ mask: UIInterfaceOrientationMask, turnTo: UIInterfaceOrientationMask) {
        allowed = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var vc = window.rootViewController
                while let v = vc {
                    v.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = v.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: turnTo)) { _ in }
        }
    }
}

/// Tells iOS which way the app may turn (see Orientation).
final class DriftAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Orientation.allowed }
    }
}

/// The system's picture in picture: the video floats over other apps and the home screen.
/// YouTube's player (the YouTube viewer) does it in its page; Drift's own video (podcasts) with AVKit.
@Observable @MainActor
final class VideoPiP: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = VideoPiP()

    /// The video is floating in picture in picture.
    var active = false
    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    @ObservationIgnored private var controller: AVPictureInPictureController?

    func toggle() {
        if Player.shared.webActive {
            YTWebPlayer.shared.togglePictureInPicture()
            return
        }
        if let c = controller, c.isPictureInPictureActive {
            c.stopPictureInPicture()
            return
        }
        guard let layer = EpisodeVideo.shared.visibleLayer,
              let c = AVPictureInPictureController(playerLayer: layer) else { return }
        c.delegate = self
        controller = c
        // It can take a moment before it's possible (the layer just got its player).
        Task {
            for _ in 0..<30 {
                if c.isPictureInPicturePossible { c.startPictureInPicture(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.active = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in
            self.active = false
            self.controller = nil
            EpisodeVideo.shared.update()
        }
    }

    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.active = false
            self.controller = nil
        }
    }

    /// The page's player went in or out of picture in picture.
    func webChanged(_ on: Bool) { active = on }
}
