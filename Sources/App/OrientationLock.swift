// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

@MainActor
final class ArchOSAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown

    nonisolated func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated {
            Self.orientationLock
        }
    }
}

@MainActor
enum OrientationLockController {
    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    static func lockToLandscape() {
        apply(.landscape)
    }

    static func restoreDefault() {
        apply(defaultMask)
    }

    static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }

    private static func apply(_ mask: UIInterfaceOrientationMask) {
        ArchOSAppDelegate.orientationLock = mask

        guard let scene = activeWindowScene() else { return }

        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }

        let current = scene.interfaceOrientation
        let alreadySatisfied: Bool = {
            switch mask {
            case .landscape:
                return current.isLandscape
            case .allButUpsideDown:
                return current != .portraitUpsideDown && current != .unknown
            case .all:
                return current != .unknown
            default:
                return false
            }
        }()

        guard !alreadySatisfied else { return }

        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
        scene.requestGeometryUpdate(preferences) { _ in }
    }
}
