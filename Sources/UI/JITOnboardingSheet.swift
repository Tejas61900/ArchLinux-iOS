// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct JITOnboardingSheet: View {
    @ObservedObject var jitManager: JITManager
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

                Toggle("Force iOS 26 TXM Universal Script", isOn: $jitManager.forceTXMScript)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                VStack(spacing: 12) {
                    Button {
                        jitManager.requestEnableJIT()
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
    }
}
