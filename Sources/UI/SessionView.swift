// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct SessionView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showKeybar = true
    @State private var showHUD = true
    @State private var jitPulse = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero

    var body: some View {
        ZStack {
            ArchGlassTheme.canvasBottom.ignoresSafeArea()

            MetalFramebufferView(zoomScale: zoomScale, panOffset: panOffset) { size in
                applyDisplayMode(coordinator.displayMode, bounds: size)
            }
            .ignoresSafeArea()

            if let frame = coordinator.currentFrame {
                Image(decorative: frame, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .ignoresSafeArea()
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().tint(ArchGlassTheme.archCyan)
                        Text(coordinator.isRFBConnected ? "Waiting for ArchGlass first frame..." : "Booting Arch Linux ARM — waiting for TigerVNC (:5900)...")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    ForEach(Array(coordinator.qemuLauncher.consoleTail.suffix(12).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(ArchGlassTheme.borderStroke, lineWidth: 1))
                .padding(.horizontal, 16)
            }

            VStack(spacing: 8) {
                if showHUD {
                    topHUDPill
                        .padding(.top, 6)
                }
                if let banner = coordinator.telemetry.thermalBanner {
                    Text(banner)
                        .font(.caption2.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(ArchGlassTheme.warnAmber.opacity(0.92), in: Capsule())
                        .foregroundStyle(.black)
                }
                Spacer()
                if showKeybar {
                    GlassKeybarView { sym, down in
                        Task { try? await coordinator.rfbClient.sendKey(keysym: sym, down: down) }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private var topHUDPill: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Circle()
                    .fill(coordinator.telemetry.isJITActive ? ArchGlassTheme.statusMint : ArchGlassTheme.warnAmber)
                    .frame(width: 7, height: 7)
                    .scaleEffect(coordinator.telemetry.isJITActive && jitPulse ? 1.35 : 0.9)
                    .opacity(coordinator.telemetry.isJITActive && jitPulse ? 0.65 : 1.0)
                    .animation(
                        coordinator.telemetry.isJITActive
                            ? .easeInOut(duration: 1.0).repeatForever(autoreverses: true)
                            : .default,
                        value: jitPulse
                    )
                    .onAppear { jitPulse = true }

                Text(coordinator.telemetry.jitStatusLabel)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(coordinator.telemetry.isJITActive ? ArchGlassTheme.statusMint : ArchGlassTheme.warnAmber)

                Text("\(coordinator.telemetry.resolutionLabel) · \(coordinator.telemetry.fps)/\(coordinator.telemetry.targetFPSCap) fps · \(coordinator.jetsam.residentMB)M · \(coordinator.telemetry.thermalLabel)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)

                FrameTimeSparkline(
                    samples: coordinator.telemetry.frameTimesMs,
                    targetMs: 1000.0 / Double(max(1, coordinator.telemetry.targetFPSCap))
                )
                .frame(width: 40, height: 14)

                Button {
                    coordinator.inputMode = (coordinator.inputMode == .trackpad) ? .directTouch : .trackpad
                } label: {
                    Label(coordinator.inputMode.rawValue, systemImage: coordinator.inputMode.icon)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ArchGlassTheme.archCyan.opacity(0.24), in: Capsule())
                        .foregroundStyle(.white)
                }

                Button {
                    Task {
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.superL, down: true)
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.superL, down: false)
                    }
                } label: {
                    Label("Rofi", systemImage: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(ArchGlassTheme.archCyan)
                }

                Menu {
                    ForEach(DesktopDisplayMode.allCases) { mode in
                        Button {
                            coordinator.displayMode = mode
                            applyDisplayMode(mode, bounds: UIScreen.main.bounds.size)
                        } label: {
                            Label(mode.rawValue, systemImage: mode == coordinator.displayMode ? "checkmark" : mode.icon)
                        }
                    }
                } label: {
                    Text(coordinator.displayMode.shortLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.10), in: Capsule())
                        .foregroundStyle(.white)
                }

                Button { showKeybar.toggle() } label: {
                    Image(systemName: "keyboard").foregroundStyle(.white)
                }

                Button { Task { await coordinator.shutdownVM() } } label: {
                    Image(systemName: "power").foregroundStyle(ArchGlassTheme.dangerCoral)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(ArchGlassTheme.borderStroke, lineWidth: 1))
        }
        .padding(.horizontal, 8)
    }

    private func applyDisplayMode(_ mode: DesktopDisplayMode, bounds: CGSize) {
        let (w, h) = mode.targetSize(for: bounds, scale: UIScreen.main.scale)
        coordinator.telemetry.updateResolution(width: Int(w), height: Int(h), scalingMode: mode.shortLabel)
        Task { try? await coordinator.rfbClient.sendSetDesktopSize(width: w, height: h) }
    }
}

private struct FrameTimeSparkline: View {
    let samples: [Double]
    let targetMs: Double

    var body: some View {
        Canvas { context, size in
            guard samples.count >= 2 else { return }
            let maxVal = max(targetMs * 1.5, samples.max() ?? 33.3, 16.7)
            var path = Path()
            for (i, sample) in samples.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(samples.count - 1)
                let y = size.height * (1.0 - CGFloat(min(sample, maxVal) / maxVal))
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            let latest = samples.last ?? 0
            let strokeColor: Color = latest <= targetMs ? ArchGlassTheme.statusMint : (latest <= targetMs * 1.6 ? ArchGlassTheme.warnAmber : ArchGlassTheme.dangerCoral)
            context.stroke(path, with: .color(strokeColor), lineWidth: 1.5)
        }
    }
}
