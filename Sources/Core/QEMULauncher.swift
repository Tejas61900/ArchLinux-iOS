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

    var debugLogURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("archos-boot-debug.log")
    }

    func start(config: VMConfig, shareDir: URL) async throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: config.diskImageURL.path) else {
            state = .error("Verified ArchOS disk image not found.")
            return
        }

        // Resolve bundled UEFI firmware code & initialize writable per-VM NVRAM vars
        guard fm.fileExists(atPath: config.efiCodeURL.path) else {
            state = .error("Missing UEFI firmware (edk2/AAVMF_CODE.fd) in app bundle.")
            return
        }
        if !fm.fileExists(atPath: config.efiVarsURL.path) {
            let bundledVars = Bundle.main.bundleURL.appendingPathComponent("edk2/AAVMF_VARS.fd")
            if fm.fileExists(atPath: bundledVars.path) {
                try? fm.createDirectory(at: config.efiVarsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: bundledVars, to: config.efiVarsURL)
            } else {
                state = .error("Missing UEFI NVRAM template (edk2/AAVMF_VARS.fd) in app bundle.")
                return
            }
        }

        // Resolve UTM-prebuilt qemu-aarch64-softmmu.framework inside app bundle
        let qemuFrameworkBin = Bundle.main.bundleURL
            .appendingPathComponent("Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu")
        guard fm.fileExists(atPath: qemuFrameworkBin.path) else {
            state = .error("Missing Frameworks/qemu-aarch64-softmmu.framework in app bundle.")
            return
        }

        // Clear stale QMP socket & serial log before launch
        try? fm.removeItem(at: config.qmpSocketURL)
        try? Data().write(to: config.serialLogURL)

        state = .booting
        let args = config.buildQEMUArguments(shareDir: shareDir)
        consoleTail = [
            "[ArchOS] Booting aarch64 VM (\(config.guestRAMMB) MB RAM, \(config.vcpuCount) vCPUs, \(config.jitMode.badgeText))",
            "[ArchOS] Runtime: qemu-aarch64-softmmu.framework",
            "[ArchOS] Disk: \(config.diskImageURL.lastPathComponent)"
        ]

        // Stream serial console log & stderr log while VM boots
        startSerialLogTail(serialURL: config.serialLogURL, stderrURL: debugLogURL)

        // Launch QEMU on dedicated 16 MiB stack pthread via dlopen/dlsym
        let launchResult = Self.invokeQEMU(
            frameworkPath: qemuFrameworkBin.path,
            stderrLogPath: debugLogURL.path,
            args: args
        )
        if let errMsg = launchResult {
            logTask?.cancel()
            logTask = nil
            consoleTail.append("[ArchOS] Launch error: \(errMsg)")
            state = .error(errMsg)
            return
        }

        // Wire QMP socket client for pause/resume/snapshot lifecycle
        let qmp = QMPClient(socketURL: config.qmpSocketURL)
        self.qmpClient = qmp
        state = .running
    }

    private static func invokeQEMU(frameworkPath: String, stderrLogPath: String, args: [String]) -> String? {
        let cArgs = args.map { strdup($0) }
        defer { cArgs.forEach { free($0) } }
        var ptrs: [UnsafePointer<CChar>?] = cArgs.map { UnsafePointer($0) }
        ptrs.append(nil)

        var errBuf = [CChar](repeating: 0, count: 512)
        let ok = frameworkPath.withCString { fwPtr in
            stderrLogPath.withCString { logPtr in
                ptrs.withUnsafeBufferPointer { argvBuf in
                    errBuf.withUnsafeMutableBufferPointer { errPtr in
                        archos_qemu_start(fwPtr, logPtr, Int32(args.count), argvBuf.baseAddress, errPtr.baseAddress, errPtr.count)
                    }
                }
            }
        }
        return ok ? nil : String(cString: errBuf)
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

    private func startSerialLogTail(serialURL: URL, stderrURL: URL) {
        logTask?.cancel()
        logTask = Task { [weak self] in
            while !Task.isCancelled {
                var merged: [String] = []
                if let errText = try? String(contentsOf: stderrURL, encoding: .utf8) {
                    merged.append(contentsOf: errText.split(separator: "\n").suffix(15).map(String.init))
                }
                if let text = try? String(contentsOf: serialURL, encoding: .utf8) {
                    merged.append(contentsOf: text.split(separator: "\n").suffix(25).map(String.init))
                }
                if !merged.isEmpty {
                    let snapshot = merged
                    await MainActor.run { self?.consoleTail = snapshot }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
