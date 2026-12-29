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
    @Published private(set) var isTXMPresent: Bool = false
    @Published private(set) var activeMode: JITMode = .tciFallback(reason: "JIT not attached")
    @Published var forceTXMScript: Bool = false

    func refreshStatus() {
        isDebugged = archos_is_cs_debugged()
        isTXMPresent = archos_is_txm_present()
        if isDebugged {
            activeMode = .jitTCG(txmBlessed: isTXMPresent || forceTXMScript)
        } else {
            activeMode = .tciFallback(reason: "Attach StikDebug for full-speed JIT")
        }
    }

    var isStikDebugInstalled: Bool {
        guard let url = URL(string: "stikdebug://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    func makeEnableJITURL() -> URL? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        var items = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "pid", value: String(getpid()))
        ]
        if forceTXMScript || isTXMPresent {
            items.append(URLQueryItem(name: "script-name", value: "universal"))
        }
        components.queryItems = items
        return components.url
    }

    @discardableResult
    func requestEnableJIT() -> Bool {
        guard let url = makeEnableJITURL() else { return false }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        return true
    }
}
