// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct GlassKeybarView: View {
    let onSendKey: (UInt32, Bool) -> Void
    @State private var latchedModifiers: Set<UInt32> = []

    private let keys: [(String, UInt32, Bool)] = [
        ("Esc", X11Keysym.escape, false),
        ("Super", X11Keysym.superL, true),
        ("Ctrl", X11Keysym.controlL, true),
        ("Alt", X11Keysym.altL, true),
        ("Tab", X11Keysym.tab, false),
        ("←", X11Keysym.left, false),
        ("↑", X11Keysym.up, false),
        ("↓", X11Keysym.down, false),
        ("→", X11Keysym.right, false)
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(keys, id: \.0) { label, sym, isMod in
                    let isLatched = latchedModifiers.contains(sym)
                    Button {
                        if isMod {
                            if isLatched {
                                latchedModifiers.remove(sym)
                                onSendKey(sym, false)
                            } else {
                                latchedModifiers.insert(sym)
                                onSendKey(sym, true)
                            }
                        } else {
                            onSendKey(sym, true)
                            onSendKey(sym, false)
                            for mod in latchedModifiers {
                                onSendKey(mod, false)
                            }
                            latchedModifiers.removeAll()
                        }
                    } label: {
                        Text(label)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isLatched ? ArchGlassTheme.archCyan : .white.opacity(0.18), lineWidth: isLatched ? 1.5 : 1)
                            )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
    }
}
