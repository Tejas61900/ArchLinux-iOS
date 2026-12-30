// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct SessionView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var keyboardObserver = KeyboardViewportObserver()
    @State private var showKeybar = true
    @State private var showSoftKeyboard = false
    @State private var showHUD = true
    @State private var jitPulse = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var cursorPoint: CGPoint = CGPoint(x: 640, y: 360)
    @State private var dragLockActive = false
    @State private var isLongPressDragging = false
    @State private var viewportSize: CGSize = .zero
    @State private var typingPreview: String = ""
    @State private var typingClearTask: Task<Void, Never>?

    private var hudTopInset: CGFloat {
        showHUD ? 44 : 10
    }

    private var effectiveBottomInset: CGFloat {
        let keybarH: CGFloat = showKeybar ? 52 : 0
        return keyboardObserver.keyboardOverlap > 0
            ? keyboardObserver.keyboardOverlap + keybarH + 12
            : 0
    }

    var body: some View {
        ZStack {
            ArchGlassTheme.canvasBottom.ignoresSafeArea()

            GeometryReader { geo in
                let fbW = max(1, coordinator.framebufferWidth)
                let fbH = max(1, coordinator.framebufferHeight)
                let screenCursor = guestToScreenPoint(
                    guest: cursorPoint,
                    container: geo.size,
                    fbWidth: fbW,
                    fbHeight: fbH,
                    zoomScale: zoomScale,
                    panOffset: panOffset
                )

                ZStack {
                    MetalFramebufferView(
                        store: coordinator.framebufferStore,
                        targetFPS: coordinator.telemetry.targetFPSCap
                    ) { size in
                        applyDisplayMode(coordinator.displayMode, bounds: size)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)

                    if coordinator.hasFirstFrame {
                        VNCTouchSurface(
                            inputMode: coordinator.inputMode,
                            fbWidth: fbW,
                            fbHeight: fbH,
                            dragLockActive: dragLockActive,
                            topInset: hudTopInset,
                            bottomInset: effectiveBottomInset,
                            cursorPoint: $cursorPoint,
                            zoomScale: $zoomScale,
                            panOffset: $panOffset,
                            isLongPressDragging: $isLongPressDragging,
                            onPointerEvent: { x, y, mask in
                                Task { try? await coordinator.rfbClient.sendPointer(x: x, y: y, buttonMask: mask) }
                            },
                            onThreeFingerSwipeUp: {
                                showSoftKeyboard = true
                            },
                            onThreeFingerSwipeDown: {
                                if showSoftKeyboard {
                                    showSoftKeyboard = false
                                } else {
                                    withAnimation(.easeInOut(duration: 0.2)) { showHUD.toggle() }
                                }
                            }
                        )
                        .frame(width: geo.size.width, height: geo.size.height)

                        // CRD gray drag ring around cursor during long-press drag or drag-lock
                        if isLongPressDragging || dragLockActive {
                            Circle()
                                .fill(Color.gray.opacity(0.28))
                                .overlay(
                                    Circle().stroke(
                                        dragLockActive ? ArchGlassTheme.archCyan.opacity(0.85) : Color.white.opacity(0.75),
                                        lineWidth: 2.2
                                    )
                                )
                                .frame(width: 44, height: 44)
                                .position(x: screenCursor.x, y: screenCursor.y)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                                .allowsHitTesting(false)
                        }

                        // Visible mouse cursor mapped accurately through zoom & pan
                        Image(systemName: "cursorarrow")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle((isLongPressDragging || dragLockActive) ? ArchGlassTheme.archCyan : .white)
                            .shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
                            .position(x: screenCursor.x + 5, y: screenCursor.y + 7)
                            .allowsHitTesting(false)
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
                }
                .onAppear { viewportSize = geo.size }
                .onChange(of: geo.size) { newSize in
                    viewportSize = newSize
                }
            }
            .ignoresSafeArea()

            // Hidden native iOS soft-keyboard bridge with live typing echo & dynamic cursor tracking
            SoftKeyboardInputView(
                isActive: $showSoftKeyboard,
                onSendKey: { sym, down in
                    Task { try? await coordinator.rfbClient.sendKey(keysym: sym, down: down) }
                },
                onTypedText: { text in
                    handleLiveTypedText(text)
                    ensureCursorVisibleAboveKeyboard(animated: true)
                },
                onBackspace: {
                    if !typingPreview.isEmpty { typingPreview.removeLast() }
                    scheduleTypingPreviewClear()
                    ensureCursorVisibleAboveKeyboard(animated: true)
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)

            VStack(spacing: 8) {
                if showHUD {
                    topHUDPill
                        .padding(.top, 6)
                } else {
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showHUD = true }
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(ArchGlassTheme.borderStroke, lineWidth: 1))
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 12)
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

                // Dynamic live typing preview capsule pinned above the keybar while typing
                if showSoftKeyboard && !typingPreview.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "keyboard")
                            .font(.caption2)
                            .foregroundStyle(ArchGlassTheme.archCyan)
                        Text(typingPreview)
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Rectangle()
                            .fill(ArchGlassTheme.archCyan)
                            .frame(width: 2, height: 14)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(ArchGlassTheme.archCyan.opacity(0.5), lineWidth: 1))
                    .transition(.opacity)
                }

                if showKeybar {
                    GlassKeybarView(
                        onSendKey: { sym, down in
                            Task { try? await coordinator.rfbClient.sendKey(keysym: sym, down: down) }
                        },
                        onRightClick: {
                            let x = UInt16(max(0, cursorPoint.x))
                            let y = UInt16(max(0, cursorPoint.y))
                            Task {
                                try? await coordinator.rfbClient.sendPointer(x: x, y: y, buttonMask: 0x04)
                                try? await coordinator.rfbClient.sendPointer(x: x, y: y, buttonMask: 0x00)
                            }
                        },
                        onToggleSoftKeyboard: {
                            showSoftKeyboard.toggle()
                        },
                        isSoftKeyboardOpen: showSoftKeyboard,
                        dragLockActive: $dragLockActive
                    )
                    .padding(.bottom, 8)
                }
            }
        }
        .onChange(of: keyboardObserver.keyboardOverlap) { _ in
            ensureCursorVisibleAboveKeyboard(animated: true)
        }
        .onChange(of: showSoftKeyboard) { open in
            if !open {
                typingPreview = ""
                typingClearTask?.cancel()
            }
        }
    }

    private func handleLiveTypedText(_ text: String) {
        if text == "\n" || text == "\r" || text == "\t" {
            typingPreview = ""
            typingClearTask?.cancel()
            return
        }
        typingPreview.append(text)
        if typingPreview.count > 36 {
            typingPreview = String(typingPreview.suffix(36))
        }
        scheduleTypingPreviewClear()
    }

    private func scheduleTypingPreviewClear() {
        typingClearTask?.cancel()
        typingClearTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled {
                await MainActor.run { typingPreview = "" }
            }
        }
    }

    private func ensureCursorVisibleAboveKeyboard(animated: Bool) {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return }
        let targetPan: CGSize
        if effectiveBottomInset > 0 {
            targetPan = autoPanOffsetForCursor(
                cursorGuest: cursorPoint,
                currentPan: panOffset,
                container: viewportSize,
                fbWidth: max(1, coordinator.framebufferWidth),
                fbHeight: max(1, coordinator.framebufferHeight),
                zoomScale: zoomScale,
                topInset: hudTopInset,
                bottomInset: effectiveBottomInset
            )
        } else {
            targetPan = clampedPanOffset(
                panOffset,
                container: viewportSize,
                fbWidth: max(1, coordinator.framebufferWidth),
                fbHeight: max(1, coordinator.framebufferHeight),
                zoomScale: zoomScale,
                topInset: hudTopInset,
                bottomInset: 0
            )
        }
        if animated {
            withAnimation(.easeOut(duration: max(0.16, keyboardObserver.animationDuration))) {
                panOffset = targetPan
            }
        } else {
            panOffset = targetPan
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
                    dragLockActive = false
                } label: {
                    Label(coordinator.inputMode.rawValue, systemImage: coordinator.inputMode.icon)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ArchGlassTheme.archCyan.opacity(0.24), in: Capsule())
                        .foregroundStyle(.white)
                }

                if zoomScale > 1.02 {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            zoomScale = 1.0
                            panOffset = .zero
                        }
                    } label: {
                        Label(String(format: "%.1f×", zoomScale), systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(ArchGlassTheme.electricIndigo.opacity(0.35), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }

                Button {
                    Task {
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.altL, down: true)
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.f1, down: true)
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.f1, down: false)
                        try? await coordinator.rfbClient.sendKey(keysym: X11Keysym.altL, down: false)
                    }
                } label: {
                    Label("Menu", systemImage: "magnifyingglass")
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
                            let bounds = viewportSize.width > 0 ? viewportSize : (OrientationLockController.activeWindowScene()?.screen.bounds.size ?? UIScreen.main.bounds.size)
                            applyDisplayMode(mode, bounds: bounds)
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

                Button { showSoftKeyboard.toggle() } label: {
                    Image(systemName: showSoftKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .foregroundStyle(showSoftKeyboard ? ArchGlassTheme.archCyan : .white)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showHUD = false }
                } label: {
                    Image(systemName: "chevron.up.circle")
                        .foregroundStyle(.white.opacity(0.8))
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
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = OrientationLockController.activeWindowScene()?.screen.scale ?? UIScreen.main.scale
        let (w, h) = mode.targetSize(for: bounds, scale: scale)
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
