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

        // Resolve bundled UEFI firmware code & always refresh clean writable NVRAM vars
        // to prevent stale/corrupt NVRAM from an unclean shutdown hanging EDK2 before serial init.
        guard fm.fileExists(atPath: config.efiCodeURL.path) else {
            state = .error("Missing UEFI firmware (edk2/AAVMF_CODE.fd) in app bundle.")
            return
        }
        let bundledVars = Bundle.main.bundleURL.appendingPathComponent("edk2/AAVMF_VARS.fd")
        guard fm.fileExists(atPath: bundledVars.path) else {
            state = .error("Missing UEFI NVRAM template (edk2/AAVMF_VARS.fd) in app bundle.")
            return
        }
        try? fm.createDirectory(at: config.efiVarsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: config.efiVarsURL.path) {
            try? fm.removeItem(at: config.efiVarsURL)
        }
        try fm.copyItem(at: bundledVars, to: config.efiVarsURL)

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

        // Wire QMP socket client before starting log tail so live QMP diagnostics can run
        let qmp = QMPClient(socketURL: config.qmpSocketURL)
        self.qmpClient = qmp

        // Stream serial console log & stderr log while VM boots
        startSerialLogTail(serialURL: config.serialLogURL, stderrURL: debugLogURL, qmp: qmp)

        // Launch QEMU on dedicated 16 MiB stack pthread via dlopen/dlsym
        let launchResult = Self.invokeQEMU(
            frameworkPath: qemuFrameworkBin.path,
            stderrLogPath: debugLogURL.path,
            args: args
        )
        if let errMsg = launchResult {
            logTask?.cancel()
            logTask = nil
            self.qmpClient = nil
            consoleTail.append("[ArchOS] Launch error: \(errMsg)")
            state = .error(errMsg)
            return
        }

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
        if let qmp = qmpClient {
            do {
                try await qmp.pauseVM()
                state = .paused
            } catch {
                fputs("[ArchOS][QMP] pauseVM failed: \(error)\n", stderr)
                fflush(stderr)
            }
        } else {
            state = .paused
        }
    }

    func resume() async {
        guard state == .paused else { return }
        if let qmp = qmpClient {
            do {
                try await qmp.resumeVM()
                state = .running
            } catch {
                fputs("[ArchOS][QMP] resumeVM failed: \(error)\n", stderr)
                fflush(stderr)
            }
        } else {
            state = .running
        }
    }

    func saveQuickSnapshot() async throws {
        try await qmpClient?.saveSnapshot(name: "quick-save")
    }

    func loadQuickSnapshot() async throws {
        try await qmpClient?.loadSnapshot(name: "quick-save")
    }

    func stop() async {
        // Cancel QMP polling before sending quit so shutdown does not race with probe reads
        logTask?.cancel()
        logTask = nil
        try? await qmpClient?.quitVM()
        await qmpClient?.disconnect()
        state = .stopped
    }

    private static func summarizeHMP(jitText: String, regText: String) -> String {
        var parts: [String] = []
        for rawLine in jitText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("TB count") || line.hasPrefix("TB phys") || line.hasPrefix("gen code size") {
                parts.append(line.replacingOccurrences(of: "  +", with: " ", options: .regularExpression))
            }
        }
        for rawLine in regText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.contains("PC=") || line.contains("PSTATE=") {
                parts.append(line.replacingOccurrences(of: "  +", with: " ", options: .regularExpression))
                break
            }
        }
        return parts.isEmpty ? "hmp=empty" : parts.joined(separator: " | ")
    }

    private func startSerialLogTail(serialURL: URL, stderrURL: URL, qmp: QMPClient) {
        logTask?.cancel()
        logTask = Task { [weak self] in
            var ticksWithoutSerial = 0
            var lastQMPDiagLine: String? = nil
            var lastHMPDiagLine: String? = nil
            while !Task.isCancelled {
                var merged: [String] = []
                if let errData = try? Data(contentsOf: stderrURL), !errData.isEmpty {
                    let errText = String(decoding: errData, as: UTF8.self)
                    merged.append(contentsOf: errText.split(whereSeparator: \.isNewline).suffix(15).map(String.init))
                }
                if let serialData = try? Data(contentsOf: serialURL), !serialData.isEmpty {
                    ticksWithoutSerial = 0
                    let text = String(decoding: serialData, as: UTF8.self)
                    let lines = text
                        .split(whereSeparator: \.isNewline)
                        .suffix(25)
                        .map { line -> String in
                            String(line.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
                        }
                        .filter { !$0.isEmpty }
                    merged.append(contentsOf: lines)
                } else {
                    ticksWithoutSerial += 1
                    if ticksWithoutSerial >= 10 {
                        let running = archos_qemu_is_running()
                        merged.append("[ArchOS] serial=0B · qemu_running=\(running) · waiting for UEFI...")
                        if (ticksWithoutSerial - 10) % 6 == 0 {
                            do {
                                let status = try await qmp.queryStatus()
                                let cpus = try await qmp.queryCPUsFast()
                                let line = "[ArchOS][QMP] status=\(status.status) running=\(status.running) cpus=\(cpus.count)"
                                if line != lastQMPDiagLine {
                                    fputs("\(line)\n", stderr)
                                    fflush(stderr)
                                    lastQMPDiagLine = line
                                }
                                merged.append(line)

                                // Probe TCG TB count and guest PC via HMP to diagnose any stall decisively
                                if (ticksWithoutSerial - 10) % 18 == 0 {
                                    let jitOut = (try? await qmp.humanMonitorCommand("info jit")) ?? ""
                                    let regOut = (try? await qmp.humanMonitorCommand("info registers")) ?? ""
                                    let hmpLine = "[ArchOS][TCG] " + Self.summarizeHMP(jitText: jitOut, regText: regOut)
                                    if hmpLine != lastHMPDiagLine {
                                        fputs("\(hmpLine)\n", stderr)
                                        fflush(stderr)
                                        lastHMPDiagLine = hmpLine
                                    }
                                    merged.append(hmpLine)
                                } else if let cachedHMP = lastHMPDiagLine {
                                    merged.append(cachedHMP)
                                }
                            } catch {
                                let line = "[ArchOS][QMP] probe error: \(error)"
                                if line != lastQMPDiagLine {
                                    fputs("\(line)\n", stderr)
                                    fflush(stderr)
                                    lastQMPDiagLine = line
                                }
                                merged.append(line)
                            }
                        } else {
                            if let cached = lastQMPDiagLine {
                                merged.append(cached)
                            }
                            if let cachedHMP = lastHMPDiagLine {
                                merged.append(cachedHMP)
                            }
                        }
                    }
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
