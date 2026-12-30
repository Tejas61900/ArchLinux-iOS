// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct DashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showCheatSheet = false
    @State private var showJITSheet = false
    @State private var showPortsSheet = false

    private var isInstallingImage: Bool {
        switch coordinator.imageManager.phase {
        case .checkingStorage, .downloading, .verifyingArchive, .decompressing, .verifyingDisk:
            return true
        default:
            return false
        }
    }

    var body: some View {
        ZStack {
            ArchGlassTheme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 20) {
                    header
                    heroCard
                    if case .error(let errMsg) = coordinator.qemuLauncher.state {
                        bootErrorBanner(errMsg)
                    }
                    desktopPresetCard
                    imageStatusCard
                    if !coordinator.jetsam.plan.hasIncreasedMemoryLimit && coordinator.jetsam.plan.physicalGB >= 6 {
                        memoryEntitlementBanner
                    }
                }
                .padding(20)
            }
        }
        .sheet(isPresented: $showCheatSheet) {
            CheatSheetView()
        }
        .sheet(isPresented: $showPortsSheet) {
            PortForwardingSheet(rules: $coordinator.portForwards)
        }
        .sheet(isPresented: $showJITSheet) {
            JITOnboardingSheet(
                jitManager: coordinator.jitManager,
                onAttachJIT: {
                    coordinator.requestJITAndAutoBoot()
                },
                onBootTCI: {
                    Task { await coordinator.bootArch(allowTCIFallback: true) }
                }
            )
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("ArchOS-iOS")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.4")-alpha · JIT-First ArchGlass Desktop")
                    .font(.caption)
                    .foregroundStyle(ArchGlassTheme.archCyan)
            }
            Spacer()
            Button {
                showPortsSheet = true
            } label: {
                Image(systemName: "network")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
            }
            Button {
                showCheatSheet = true
            } label: {
                Image(systemName: "questionmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private var heroButtonTitle: String {
        if !coordinator.isImageInstalled {
            return isInstallingImage ? "Installing ArchGlass Image..." : "Download ArchGlass Image"
        }
        return coordinator.jitManager.isDebugged ? "Boot ArchGlass (JIT)" : "Attach JIT & Auto-Boot"
    }

    private var heroButtonIcon: String {
        if !coordinator.isImageInstalled {
            return isInstallingImage ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill"
        }
        return coordinator.jitManager.isDebugged ? "play.fill" : "bolt.fill"
    }

    private var heroCard: some View {
        ArchGlassCard {
            VStack(spacing: 18) {
                HStack {
                    Label("Arch Linux ARM", systemImage: "desktopcomputer")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(coordinator.jitManager.activeMode.isJIT ? "JIT READY" : "NEEDS JIT")
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            (coordinator.jitManager.activeMode.isJIT ? ArchGlassTheme.statusMint : ArchGlassTheme.warnAmber).opacity(0.22),
                            in: Capsule()
                        )
                        .foregroundStyle(coordinator.jitManager.activeMode.isJIT ? ArchGlassTheme.statusMint : ArchGlassTheme.warnAmber)
                }

                HStack(spacing: 22) {
                    ArchGlassMetricRing(
                        label: "Guest RAM",
                        valueText: "\(coordinator.jetsam.plan.guestRAMMB)M",
                        progress: Double(coordinator.jetsam.plan.guestRAMMB) / 4096.0,
                        tint: ArchGlassTheme.archCyan
                    )
                    ArchGlassMetricRing(
                        label: "Free Headroom",
                        valueText: "\(coordinator.jetsam.availableMB)M",
                        progress: min(1.0, Double(coordinator.jetsam.availableMB) / 4096.0),
                        tint: ArchGlassTheme.electricIndigo
                    )
                    ArchGlassMetricRing(
                        label: "Thermal",
                        valueText: coordinator.telemetry.thermalLabel,
                        progress: coordinator.telemetry.thermalState == .nominal ? 0.25 : 0.75,
                        tint: ArchGlassTheme.statusMint
                    )
                }

                Button {
                    if !coordinator.isImageInstalled {
                        if let manifestURL = coordinator.releaseSource.latestManifestURL,
                           let imageURL = coordinator.releaseSource.latestImageURL {
                            Task {
                                await coordinator.imageManager.startInstall(manifestRemoteURL: manifestURL, imageRemoteURL: imageURL)
                            }
                        }
                        return
                    }
                    coordinator.jitManager.refreshStatus()
                    if coordinator.jitManager.isDebugged {
                        Task { await coordinator.bootArch(allowTCIFallback: false) }
                    } else if coordinator.jitManager.isStikDebugInstalled {
                        coordinator.requestJITAndAutoBoot()
                    } else {
                        showJITSheet = true
                    }
                } label: {
                    Label(heroButtonTitle, systemImage: heroButtonIcon)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            LinearGradient(
                                colors: [ArchGlassTheme.archCyan, ArchGlassTheme.electricIndigo],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .foregroundStyle(.white)
                }
                .disabled(isInstallingImage)
                .opacity(isInstallingImage ? 0.65 : 1.0)
            }
        }
    }

    private func bootErrorBanner(_ message: String) -> some View {
        ArchGlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Label("VM Boot Error", systemImage: "exclamationmark.octagon.fill")
                    .font(.caption.bold())
                    .foregroundStyle(ArchGlassTheme.dangerCoral)
                Text(message)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.9))
                Text("Full log: Files → On My iPhone → ArchOS → archos-boot-debug.log")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var desktopPresetCard: some View {
        ArchGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Desktop Display & Input")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)

                Picker("Display Scale", selection: $coordinator.displayMode) {
                    ForEach(DesktopDisplayMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Input Mode", selection: $coordinator.inputMode) {
                    ForEach(DesktopInputMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var imageStatusCard: some View {
        ArchGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Pre-Riced ArchGlass Image")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    if coordinator.releaseSource.isValidOwnerRepo {
                        Text(coordinator.releaseSource.ownerRepo)
                            .font(.caption2.monospaced())
                            .foregroundStyle(ArchGlassTheme.archCyan)
                    }
                }

                switch coordinator.imageManager.phase {
                case .notInstalled:
                    Text("Not downloaded yet. Requires ≥ 3.0 GB free storage (offline-ready after first download).")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                    if let manifestURL = coordinator.releaseSource.latestManifestURL,
                       let imageURL = coordinator.releaseSource.latestImageURL {
                        Button("Download Latest ArchGlass Image") {
                            Task {
                                await coordinator.imageManager.startInstall(manifestRemoteURL: manifestURL, imageRemoteURL: imageURL)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ArchGlassTheme.archCyan)
                    }
                case .checkingStorage:
                    ProgressView("Checking device storage...").tint(ArchGlassTheme.archCyan)
                case .downloading(let p, let mbps, let eta):
                    ProgressView(value: p).tint(ArchGlassTheme.archCyan)
                    Text(String(format: "Downloading %.0f%% · %.1f MB/s · %ds left", p * 100, mbps, eta))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                case .verifyingArchive(let p), .verifyingDisk(let p):
                    ProgressView(value: p).tint(ArchGlassTheme.statusMint)
                    Text(String(format: "Verifying SHA-256 integrity (%.0f%%)...", p * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                case .decompressing(let p, let eta):
                    ProgressView(value: p).tint(ArchGlassTheme.electricIndigo)
                    Text(String(format: "Decompressing .xz image %.0f%% · %ds left", p * 100, eta))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                case .ready(let version):
                    Label("Verified & Ready (\(version))", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ArchGlassTheme.statusMint)
                case .failed(let msg):
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(ArchGlassTheme.dangerCoral)
                }
            }
        }
    }

    private var memoryEntitlementBanner: some View {
        ArchGlassCard {
            HStack(spacing: 12) {
                Image(systemName: "memorychip")
                    .foregroundStyle(ArchGlassTheme.warnAmber)
                Text("Memory cap is ~3.3 GB (SideStore default). Guest RAM is safely clamped to \(coordinator.jetsam.plan.guestRAMMB) MB to prevent Jetsam kills.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
    }
}
