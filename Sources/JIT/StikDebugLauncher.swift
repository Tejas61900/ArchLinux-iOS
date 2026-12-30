// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine
import UIKit

enum JITMode: Equatable {
    case jitTCG(txmBlessed: Bool)
    case tciFallback(reason: String)

    var badgeText: String {
        switch self {
        case .jitTCG(let txm): return txm ? "JIT·TXM" : "JIT"
        case .tciFallback: return "TCI"
        }
    }

    var isJIT: Bool {
        if case .jitTCG = self { return true }
        return false
    }
}

@MainActor
final class JITManager: ObservableObject {
    @Published private(set) var isDebugged: Bool = false
    @Published private(set) var isPTraced: Bool = false
    @Published private(set) var isTXMPresent: Bool = false
    @Published private(set) var activeMode: JITMode = .tciFallback(reason: "JIT not attached")
    @Published var forceTXMScript: Bool = false
    @Published var lastLaunchError: String? = nil

    func refreshStatus() {
        isDebugged = archos_is_cs_debugged()
        isPTraced = archos_is_p_traced()
        isTXMPresent = archos_is_txm_present()
        if isDebugged {
            lastLaunchError = nil
            activeMode = .jitTCG(txmBlessed: isTXMPresent || forceTXMScript)
        } else {
            activeMode = .tciFallback(reason: "Attach StikDebug for full-speed JIT")
        }
    }

    private var preferredScheme: String? {
        for scheme in ["stikdebug", "stikjit"] {
            if let url = URL(string: "\(scheme)://"), UIApplication.shared.canOpenURL(url) {
                return scheme
            }
        }
        return nil
    }

    var isStikDebugInstalled: Bool {
        preferredScheme != nil
    }

    func makeEnableJITURL(scheme: String? = nil) -> URL? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        var components = URLComponents()
        components.scheme = scheme ?? preferredScheme ?? "stikdebug"
        components.host = "enable-jit"
        var items = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "pid", value: String(getpid()))
        ]
        // UTM's bundled qemu-aarch64-softmmu.framework (QEMU 10.0.12-utm) triggers brk #0x69
        // inside _tcg_region_init when iOS >= 26 and P_TRACED == 1, which requires StikDebug's
        // "legacy.js" script rather than "universal.js" (universal.js rejects brk #0x69).
        if forceTXMScript || isTXMPresent || archos_is_txm_present() {
            items.append(URLQueryItem(name: "script-name", value: "legacy.js"))
        }
        components.queryItems = items
        return components.url
    }

    func requestEnableJIT(completion: ((Bool) -> Void)? = nil) {
        lastLaunchError = nil
        refreshStatus()
        let targetScheme = preferredScheme ?? "stikdebug"
        guard let primaryURL = makeEnableJITURL(scheme: targetScheme) else {
            lastLaunchError = "Could not determine app bundle ID for StikDebug."
            completion?(false)
            return
        }
        UIApplication.shared.open(primaryURL, options: [:]) { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if success {
                    completion?(true)
                    return
                }
                // Fallback to legacy stikjit:// scheme if stikdebug:// failed
                if targetScheme != "stikjit", let fallbackURL = self.makeEnableJITURL(scheme: "stikjit") {
                    UIApplication.shared.open(fallbackURL, options: [:]) { [weak self] fallbackSuccess in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if !fallbackSuccess {
                                self.lastLaunchError = "StikDebug is not installed or couldn't be opened. Install StikDebug (stikdebug.xyz) or attach JIT manually from StikDebug/SideStore and return to ArchOS, or continue in No-JIT (TCI) mode below."
                            }
                            completion?(fallbackSuccess)
                        }
                    }
                } else {
                    self.lastLaunchError = "StikDebug is not installed or couldn't be opened. Install StikDebug (stikdebug.xyz) or attach JIT manually from StikDebug/SideStore and return to ArchOS, or continue in No-JIT (TCI) mode below."
                    completion?(false)
                }
            }
        }
    }
}
