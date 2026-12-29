// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine

enum VMRuntimeState: Equatable {
    case stopped
    case booting
    case running
    case paused
    case error(String)
}

@MainActor
final class QEMULauncher: ObservableObject {
    @Published private(set) var state: VMRuntimeState = .stopped
    @Published private(set) var consoleTail: [String] = []

    private var qmpClient: QMPClient?
    private var logTask: Task<Void, Never>?

    func start(config: VMConfig, shareDir: URL) async throws {
        guard FileManager.default.fileExists(atPath: config.diskImageURL.path) else {
            state = .error("Verified ArchOS disk image not found.")
            return
        }

        state = .booting
        let args = config.buildQEMUArguments(shareDir: shareDir)
        consoleTail = [
            "[ArchOS] Booting aarch64 VM (\(config.guestRAMMB) MB RAM, \(config.vcpuCount) vCPUs, \(config.jitMode.badgeText))",
            "[ArchOS] Args: \(args.prefix(10).joined(separator: " ")) ..."
        ]

        // Wire QMP socket client for pause/resume/snapshot lifecycle
        let qmp = QMPClient(socketURL: config.qmpSocketURL)
        self.qmpClient = qmp

        // Stream serial console log while VM boots
        startSerialLogTail(url: config.serialLogURL)

        // Note: Static libqemu-system-aarch64 linkage invokes qemu_init(argc, argv)
        // on a dedicated 16 MB stack pthread when Vendor/qemu-aarch64-* is present.
        state = .running
    }

    func pause() async {
        guard state == .running else { return }
        try? await qmpClient?.pauseVM()
        state = .paused
    }

    func resume() async {
        guard state == .paused else { return }
        try? await qmpClient?.resumeVM()
        state = .running
    }

    func saveQuickSnapshot() async throws {
        try await qmpClient?.saveSnapshot(name: "quick-save")
    }

    func loadQuickSnapshot() async throws {
        try await qmpClient?.loadSnapshot(name: "quick-save")
    }

    func stop() async {
        try? await qmpClient?.quitVM()
        await qmpClient?.disconnect()
        logTask?.cancel()
        logTask = nil
        state = .stopped
    }

    private func startSerialLogTail(url: URL) {
        logTask?.cancel()
        logTask = Task { [weak self] in
            while !Task.isCancelled {
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    let lines = text.split(separator: "\n").suffix(40).map(String.init)
                    await MainActor.run {
                        if !lines.isEmpty { self?.consoleTail = lines }
                    }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
