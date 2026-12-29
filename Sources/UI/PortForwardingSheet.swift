// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct PortForwardingSheet: View {
    @Binding var rules: [PortForwardRule]
    @Environment(\.dismiss) private var dismiss

    @State private var newLabel = ""
    @State private var newHostPort = ""
    @State private var newGuestPort = ""
    @State private var newProto: PortForwardRule.Proto = .tcp
    @State private var validationError: String?

    private let presets: [(String, UInt16)] = [("React/Next", 3000), ("Vite", 5173), ("Jupyter", 8888)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Bound strictly to 127.0.0.1 (ports ≥ 1024)", systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Active Port Rules") {
                    ForEach($rules) { $rule in
                        Toggle(isOn: $rule.enabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name)
                                Text("127.0.0.1:\(rule.hostPort) → :\(rule.guestPort) (\(rule.proto.rawValue.uppercased()))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(rule.locked && rule.hostPort == 5900)
                    }
                }

                Section("Add Custom Dev Port") {
                    HStack {
                        ForEach(presets, id: \.1) { name, port in
                            Button("\(port)") {
                                newLabel = name
                                newHostPort = "\(port)"
                                newGuestPort = "\(port)"
                                validationError = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    TextField("Label (e.g. Vite Dev)", text: $newLabel)
                    HStack {
                        TextField("Host ≥ 1024", text: $newHostPort)
                            .keyboardType(.numberPad)
                        TextField("Guest", text: $newGuestPort)
                            .keyboardType(.numberPad)
                    }
                    Picker("Protocol", selection: $newProto) {
                        ForEach(PortForwardRule.Proto.allCases, id: \.self) { proto in
                            Text(proto.rawValue.uppercased()).tag(proto)
                        }
                    }
                    .pickerStyle(.segmented)

                    if let validationError {
                        Text(validationError).font(.caption).foregroundStyle(.red)
                    }

                    Button("Add Forward") {
                        addRule()
                    }
                }
            }
            .navigationTitle("Port Forwarding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func addRule() {
        let trimmed = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            validationError = "Service label cannot be empty."
            return
        }
        guard let hp = UInt16(newHostPort), hp >= 1024 else {
            validationError = "Host port must be between 1024 and 65535."
            return
        }
        let gp = UInt16(newGuestPort) ?? hp
        guard gp >= 1 else {
            validationError = "Guest port must be between 1 and 65535."
            return
        }
        guard !rules.contains(where: { $0.hostPort == hp && $0.proto == newProto }) else {
            validationError = "Host port \(hp) is already forwarded."
            return
        }
        rules.append(PortForwardRule(id: UUID(), name: trimmed, proto: newProto, hostPort: hp, guestPort: gp, enabled: true, locked: false))
        newLabel = ""
        newHostPort = ""
        newGuestPort = ""
        validationError = nil
    }
}
