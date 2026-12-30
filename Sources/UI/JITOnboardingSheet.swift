// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct JITOnboardingSheet: View {
    @ObservedObject var jitManager: JITManager
    let onAttachJIT: () -> Void
    let onBootTCI: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ArchGlassTheme.background.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(ArchGlassTheme.archCyan)

                Text("Enable JIT for Full-Speed Arch")
                    .font(.title3.bold())
                    .foregroundStyle(.white)

                Text("ArchOS runs fastest with StikDebug JIT attached. Without JIT, ArchOS boots safely in No-JIT TCI mode (slower GUI).")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.75))

                Toggle("Force iOS 26/27 TXM Legacy Script (legacy.js)", isOn: $jitManager.forceTXMScript)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                if let errorText = jitManager.lastLaunchError {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(ArchGlassTheme.warnAmber)
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.leading)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ArchGlassTheme.warnAmber.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                } else if !jitManager.isStikDebugInstalled {
                    Text("StikDebug was not detected automatically. Tapping below will still try to launch it, or you can attach JIT manually and return to ArchOS.")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(ArchGlassTheme.warnAmber.opacity(0.9))
                }

                VStack(spacing: 12) {
                    Button {
                        onAttachJIT()
                    } label: {
                        Label("Attach JIT via StikDebug", systemImage: "bolt.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(ArchGlassTheme.archCyan, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.white)
                            .font(.headline)
                    }

                    Button {
                        dismiss()
                        onBootTCI()
                    } label: {
                        Text("Continue in Slow No-JIT Mode (TCI)")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.white)
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding(24)
        }
        .onChange(of: jitManager.isDebugged) { isDebugged in
            if isDebugged {
                dismiss()
            }
        }
    }
}
