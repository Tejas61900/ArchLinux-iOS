// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine
import SwiftUI
import CoreGraphics

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var isInSession: Bool = false
    @Published var isBootingSplash: Bool = false
    @Published var pendingAutoBootAfterJIT: Bool = false
    @Published var displayMode: DesktopDisplayMode = .desktop1080p
    @Published var inputMode: DesktopInputMode = .trackpad
    @Published var portForwards: [PortForwardRule] = PortForwardRule.defaults
    @Published var releaseSource: ReleaseSourceConfig = ReleaseSourceConfig.defaultFromBundle()
    @Published var currentFrame: CGImage?
    @Published var isRFBConnected: Bool = false

    let jitManager = JITManager()
    let jetsam = JetsamGuardian()
    let imageManager = ImageManager()
    let qemuLauncher = QEMULauncher()
    let telemetry = TelemetryMonitor()
    let rfbClient = RFBClient()
    let audioBridge = AudioBridge()
    let filesBridge = FilesWebDAVBridge()
    private var hardwareInput: HardwareInputBridge?
    private var rfbConnectTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private let pendingTimestampKey = "archos.pendingAutoBootTimestamp"
    private let autoBootTTL: TimeInterval = 120

    var isImageInstalled: Bool {
        if case .ready = imageManager.phase { return true }
        return false
    }

    init() {
        jitManager.refreshStatus()
        jetsam.refreshPlan()
        hardwareInput = HardwareInputBridge(rfb: rfbClient)
        Publishers.MergeMany(
            jitManager.objectWillChange,
            jetsam.objectWillChange,
            imageManager.objectWillChange,
            qemuLauncher.objectWillChange,
            telemetry.objectWillChange
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.objectWillChange.send() }
        .store(in: &cancellables)
    }

    func requestJITAndAutoBoot(completion: ((Bool) -> Void)? = nil) {
        guard isImageInstalled else {
            completion?(false)
            return
        }
        jitManager.refreshStatus()
        if jitManager.isDebugged {
            completion?(true)
            Task { await bootArch(allowTCIFallback: false) }
            return
        }
        pendingAutoBootAfterJIT = true
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: pendingTimestampKey)
        jitManager.requestEnableJIT { [weak self] opened in
            if !opened {
                self?.clearPendingAutoBoot()
            }
            completion?(opened)
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard url.scheme == "archos", url.host == "jit-ready" else { return }
        attemptPendingAutoBootIfReady()
    }

    func bootArch(allowTCIFallback: Bool) async {
        guard isImageInstalled else { return }
        jitManager.refreshStatus()
        jetsam.refreshPlan()
        if !jitManager.isDebugged && !allowTCIFallback { return }
        guard await imageManager.verifyImageBeforeBoot() else { return }

        isBootingSplash = true
        let tmp = FileManager.default.temporaryDirectory
        let (w, h) = displayMode.targetSize(for: UIScreen.main.bounds.size, scale: UIScreen.main.scale)
        let config = VMConfig(
            guestRAMMB: jetsam.plan.guestRAMMB,
            vcpuCount: min(4, max(2, ProcessInfo.processInfo.activeProcessorCount - 2)),
            tbCacheMB: jetsam.plan.tbCacheMB,
            jitMode: jitManager.activeMode,
            displayWidth: Int(w),
            displayHeight: Int(h),
            diskImageURL: imageManager.diskImageURL,
            efiCodeURL: Bundle.main.bundleURL.appendingPathComponent("edk2/AAVMF_CODE.fd"),
            efiVarsURL: imageManager.vmDirectoryURL.appendingPathComponent("AAVMF_VARS.fd"),
            serialLogURL: tmp.appendingPathComponent("archos-serial.log"),
            qmpSocketURL: tmp.appendingPathComponent("q.sock"),
            portForwards: portForwards
        )

        filesBridge.start(port: 18080)
        jetsam.startMonitoring { [weak self] in
            await self?.qemuLauncher.pause()
        }
        telemetry.updateResolution(width: Int(w), height: Int(h), scalingMode: displayMode.shortLabel)
        telemetry.start(isJITActive: jitManager.isDebugged) { [weak self] in
            await self?.qemuLauncher.pause()
        }

        try? await qemuLauncher.start(config: config, shareDir: Bundle.main.bundleURL)
        isBootingSplash = false
        if case .error = qemuLauncher.state {
            return
        }
        isInSession = true
        startRFBConnectLoop()
    }

    private func startRFBConnectLoop() {
        rfbConnectTask?.cancel()
        isRFBConnected = false
        currentFrame = nil

        rfbConnectTask = Task { [weak self] in
            guard let self else { return }
            await self.rfbClient.setFrameHandler { [weak self] image, width, height in
                Task { @MainActor [weak self] in
                    self?.currentFrame = image
                    self?.telemetry.recordFrame(latencyMs: 16)
                    self?.telemetry.updateResolution(width: width, height: height, scalingMode: self?.displayMode.shortLabel ?? "1080p")
                }
            }

            while !Task.isCancelled {
                do {
                    try await self.rfbClient.connect(host: "127.0.0.1", port: 5900)
                    await MainActor.run { self.isRFBConnected = true }
                    // Stay attached until RFB disconnects
                    while !Task.isCancelled {
                        let connected = await self.rfbClient.isConnected
                        if !connected { break }
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                    await MainActor.run { self.isRFBConnected = false }
                } catch {
                    // TigerVNC still booting inside Arch Linux; retry shortly
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background:
            Task { await qemuLauncher.pause() }
        case .active:
            jitManager.refreshStatus()
            telemetry.updateJITStatus(isActive: jitManager.isDebugged)
            if !isInSession {
                attemptPendingAutoBootIfReady()
            } else {
                Task {
                    await qemuLauncher.resume()
                    try? await rfbClient.requestFramebufferUpdate(incremental: false)
                }
            }
        default:
            break
        }
    }

    func shutdownVM() async {
        rfbConnectTask?.cancel()
        rfbConnectTask = nil
        isRFBConnected = false
        currentFrame = nil
        audioBridge.stop()
        filesBridge.stop()
        telemetry.stop()
        jetsam.stopMonitoring()
        await rfbClient.disconnect()
        await qemuLauncher.stop()
        isBootingSplash = false
        isInSession = false
    }

    private func attemptPendingAutoBootIfReady() {
        guard pendingAutoBootAfterJIT, isImageInstalled, !isInSession, !isBootingSplash else { return }
        let ts = UserDefaults.standard.double(forKey: pendingTimestampKey)
        if ts > 0, Date().timeIntervalSince1970 - ts > autoBootTTL {
            clearPendingAutoBoot()
            return
        }
        jitManager.refreshStatus()
        guard jitManager.isDebugged else { return }
        clearPendingAutoBoot()
        Task { await bootArch(allowTCIFallback: false) }
    }

    private func clearPendingAutoBoot() {
        pendingAutoBootAfterJIT = false
        UserDefaults.standard.removeObject(forKey: pendingTimestampKey)
    }
}
