// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

enum ArchGlassTheme {
    static let canvasTop      = Color(red: 0.039, green: 0.047, blue: 0.075)
    static let canvasBottom   = Color(red: 0.016, green: 0.020, blue: 0.035)
    static let archCyan       = Color(red: 0.090, green: 0.576, blue: 0.820)
    static let electricIndigo = Color(red: 0.365, green: 0.376, blue: 0.961)
    static let statusMint     = Color(red: 0.180, green: 0.835, blue: 0.620)
    static let warnAmber      = Color(red: 0.980, green: 0.686, blue: 0.220)
    static let dangerCoral    = Color(red: 0.960, green: 0.365, blue: 0.365)

    static let borderStroke = LinearGradient(
        colors: [.white.opacity(0.22), .white.opacity(0.04)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let background = LinearGradient(
        colors: [canvasTop, canvasBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct ArchGlassCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(ArchGlassTheme.borderStroke, lineWidth: 1)
            )
            .shadow(color: ArchGlassTheme.archCyan.opacity(0.08), radius: 24, y: 12)
    }
}

struct ArchGlassMetricRing: View {
    let label: String
    let valueText: String
    let progress: Double
    let tint: Color

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.10), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: min(max(progress, 0), 1))
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.35), value: progress)
                Text(valueText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 66, height: 66)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.68))
        }
    }
}
