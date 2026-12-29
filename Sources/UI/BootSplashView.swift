// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct ArchGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.50, y: h * 0.04))
        p.addCurve(to: CGPoint(x: w * 0.08, y: h * 0.94),
                   control1: CGPoint(x: w * 0.36, y: h * 0.36),
                   control2: CGPoint(x: w * 0.22, y: h * 0.68))
        p.addQuadCurve(to: CGPoint(x: w * 0.37, y: h * 0.80),
                       control: CGPoint(x: w * 0.23, y: h * 0.83))
        p.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.54),
                   control1: CGPoint(x: w * 0.39, y: h * 0.66),
                   control2: CGPoint(x: w * 0.44, y: h * 0.54))
        p.addCurve(to: CGPoint(x: w * 0.63, y: h * 0.80),
                   control1: CGPoint(x: w * 0.56, y: h * 0.54),
                   control2: CGPoint(x: w * 0.61, y: h * 0.66))
        p.addQuadCurve(to: CGPoint(x: w * 0.92, y: h * 0.94),
                       control: CGPoint(x: w * 0.77, y: h * 0.83))
        p.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.04),
                   control1: CGPoint(x: w * 0.78, y: h * 0.68),
                   control2: CGPoint(x: w * 0.64, y: h * 0.36))
        p.closeSubpath()
        return p
    }
}

struct BootSplashView: View {
    let statusText: String
    let dmesgLines: [String]

    @State private var strokeProgress: CGFloat = 0
    @State private var auraPulse = false
    @State private var showDmesg = false

    var body: some View {
        ZStack {
            ArchGlassTheme.background.ignoresSafeArea()

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            ArchGlassTheme.archCyan.opacity(auraPulse ? 0.36 : 0.18),
                            ArchGlassTheme.electricIndigo.opacity(auraPulse ? 0.26 : 0.12),
                            .clear
                        ],
                        center: .center,
                        startRadius: 10,
                        endRadius: 220
                    )
                )
                .frame(width: 420, height: 420)
                .blur(radius: 36)
                .scaleEffect(auraPulse ? 1.08 : 0.94)
                .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: auraPulse)

            VStack(spacing: 22) {
                Spacer()
                ZStack {
                    ArchGlyphShape()
                        .stroke(ArchGlassTheme.archCyan.opacity(0.22), lineWidth: 2)
                        .frame(width: 112, height: 112)
                    ArchGlyphShape()
                        .trim(from: 0, to: strokeProgress)
                        .stroke(
                            LinearGradient(
                                colors: [ArchGlassTheme.archCyan, ArchGlassTheme.electricIndigo],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: 112, height: 112)
                        .shadow(color: ArchGlassTheme.archCyan.opacity(0.65), radius: 14)
                }

                VStack(spacing: 6) {
                    Text("ArchOS")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(statusText)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(ArchGlassTheme.archCyan)
                }

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showDmesg.toggle()
                    }
                } label: {
                    Label(showDmesg ? "Hide Live Console" : "Live Console", systemImage: "terminal")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                }

                if showDmesg {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(dmesgLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .frame(maxWidth: 460, maxHeight: 165)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(ArchGlassTheme.archCyan.opacity(0.28), lineWidth: 0.8)
                    )
                }

                Spacer()
            }
            .padding(24)
        }
        .onAppear {
            auraPulse = true
            withAnimation(.easeInOut(duration: 1.35)) {
                strokeProgress = 1.0
            }
        }
    }
}
