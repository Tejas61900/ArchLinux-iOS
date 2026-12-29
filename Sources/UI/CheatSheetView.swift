// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct CheatSheetView: View {
    @Environment(\.dismiss) private var dismiss

    private let rows: [(String, String)] = [
        ("Left Click", "Single tap"),
        ("Right Click", "Two-finger tap"),
        ("Scroll", "Two-finger vertical drag"),
        ("Zoom / Pan", "Pinch to zoom"),
        ("Toggle HUD & Keybar", "Three-finger swipe"),
        ("Toggle Telemetry Pill", "Three-finger double-tap"),
        ("App Launcher (Rofi)", "Super key or Top-Left Arch icon"),
        ("Auto-Pause VM", "Switch apps or return Home")
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                ArchGlassTheme.background.ignoresSafeArea()
                List {
                    ForEach(rows, id: \.0) { action, gesture in
                        HStack {
                            Text(action)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(gesture)
                                .font(.caption)
                                .foregroundStyle(ArchGlassTheme.archCyan)
                        }
                        .listRowBackground(Color.white.opacity(0.05))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("ArchGlass Gestures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
