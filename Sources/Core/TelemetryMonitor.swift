// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine
import QuartzCore

@MainActor
final class TelemetryMonitor: ObservableObject {
    static let maxSparklineSamples = 24

    @Published var isVisible: Bool = true
    @Published private(set) var fps: Int = 0
    @Published private(set) var latencyMs: Int = 0
    @Published private(set) var frameTimeMs: Double = 0
    @Published private(set) var frameTimesMs: [Double] = []
    @Published private(set) var resolutionWidth: Int = 1920
    @Published private(set) var resolutionHeight: Int = 1080
    @Published private(set) var scalingModeLabel: String = "1080p"
    @Published private(set) var isJITActive: Bool = false
    @Published private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var targetFPSCap: Int = 60
    @Published private(set) var thermalBanner: String?

    private var frameCount: Int = 0
    private var lastFrameTimestamp: CFTimeInterval?
    private var sampleTimer: Task<Void, Never>?

    var thermalLabel: String {
        switch thermalState {
        case .nominal:  return "NOM"
        case .fair:     return "FAIR"
        case .serious:  return "SER"
        case .critical: return "CRIT"
        @unknown default: return "NOM"
        }
    }

    var resolutionLabel: String {
        "\(resolutionWidth)×\(resolutionHeight)"
    }

    var jitStatusLabel: String {
        isJITActive ? "JIT Active" : "TCI Fallback"
    }

    var avgFrameTimeMs: Double {
        guard !frameTimesMs.isEmpty else { return 0 }
        return frameTimesMs.reduce(0, +) / Double(frameTimesMs.count)
    }

    var frameTimeBadge: String {
        String(format: "%.1fms", avgFrameTimeMs > 0 ? avgFrameTimeMs : frameTimeMs)
    }

    func updateJITStatus(isActive: Bool) {
        isJITActive = isActive
        applyGovernor()
    }

    func updateResolution(width: Int, height: Int, scalingMode: String? = nil) {
        resolutionWidth = width
        resolutionHeight = height
        if let scalingMode {
            scalingModeLabel = scalingMode
        }
    }

    func recordFrame(latencyMs: Int, frameDurationMs: Double? = nil) {
        frameCount += 1
        self.latencyMs = latencyMs
        let now = CACurrentMediaTime()
        let dtMs = frameDurationMs ?? (lastFrameTimestamp.map { (now - $0) * 1000.0 } ?? Double(latencyMs))
        lastFrameTimestamp = now
        frameTimeMs = dtMs
        frameTimesMs.append(min(max(dtMs, 0), 250))
        if frameTimesMs.count > Self.maxSparklineSamples {
            frameTimesMs.removeFirst(frameTimesMs.count - Self.maxSparklineSamples)
        }
    }

    func start(isJITActive: Bool = false, onCriticalThermalPause: @escaping () async -> Void) {
        stop()
        self.isJITActive = isActiveOrDefault(isJITActive)
        applyGovernor()
        sampleTimer = Task { [weak self] in
            var criticalSeconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await MainActor.run {
                    guard let self else { return }
                    self.fps = self.frameCount
                    self.frameCount = 0
                    self.thermalState = ProcessInfo.processInfo.thermalState
                    self.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                    self.applyGovernor()
                }
                if ProcessInfo.processInfo.thermalState == .critical {
                    criticalSeconds += 1
                    if criticalSeconds >= 30 {
                        await onCriticalThermalPause()
                        criticalSeconds = 0
                    }
                } else {
                    criticalSeconds = 0
                }
            }
        }
    }

    private func isActiveOrDefault(_ active: Bool) -> Bool { active }

    func stop() {
        sampleTimer?.cancel()
        sampleTimer = nil
        lastFrameTimestamp = nil
        frameTimesMs.removeAll(keepingCapacity: true)
    }

    private func applyGovernor() {
        switch thermalState {
        case .nominal, .fair:
            // Keep full 60 FPS in both nominal and fair thermal states when JIT is active
            targetFPSCap = isJITActive ? (isLowPowerMode ? 30 : 60) : (isLowPowerMode ? 15 : 30)
            thermalBanner = nil
        case .serious:
            targetFPSCap = isLowPowerMode ? 15 : 20
            thermalBanner = "Device warm — capped to \(targetFPSCap) FPS to save battery"
        case .critical:
            targetFPSCap = 5
            thermalBanner = "Critical thermal state — VM will auto-pause in 30s"
        @unknown default:
            targetFPSCap = 60
        }
    }
}
