// SPDX-License-Identifier: GPL-2.0-or-later
import CoreGraphics

enum DesktopDisplayMode: String, CaseIterable, Identifiable {
    case nativeRetina = "Native Retina"
    case desktop1080p = "Desktop 1080p"
    case compact720p  = "Compact 720p"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .nativeRetina: return "Retina"
        case .desktop1080p: return "1080p"
        case .compact720p:  return "720p"
        }
    }

    var icon: String {
        switch self {
        case .nativeRetina: return "sparkles.rectangle.stack"
        case .desktop1080p: return "desktopcomputer"
        case .compact720p:  return "bolt.square"
        }
    }

    func targetSize(for screenBounds: CGSize, scale: CGFloat) -> (width: UInt16, height: UInt16) {
        // VM sessions are always landscape-oriented; normalize bounds so a portrait
        // UIScreen or transient rotation pass can never emit 1080x1920 / 720x1280.
        let landscapeW = max(screenBounds.width, screenBounds.height)
        let landscapeH = min(screenBounds.width, screenBounds.height)
        switch self {
        case .nativeRetina:
            let w = Int((landscapeW * scale) / 2) * 2
            let h = Int((landscapeH * scale) / 2) * 2
            return (UInt16(clamping: max(640, min(w, 2560))),
                    UInt16(clamping: max(480, min(h, 1600))))
        case .desktop1080p:
            return (1920, 1080)
        case .compact720p:
            return (1280, 720)
        }
    }
}

enum DesktopInputMode: String, CaseIterable, Identifiable {
    case trackpad = "Trackpad"
    case directTouch = "Touch"

    var id: String { rawValue }

    var icon: String {
        self == .trackpad ? "computermouse.fill" : "hand.tap.fill"
    }
}
