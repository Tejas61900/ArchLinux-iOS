// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

struct PortForwardRule: Codable, Identifiable, Equatable {
    enum Proto: String, Codable, CaseIterable {
        case tcp
        case udp
    }

    let id: UUID
    var name: String
    var proto: Proto
    var hostPort: UInt16
    var guestPort: UInt16
    var enabled: Bool
    var locked: Bool

    var isValid: Bool {
        hostPort >= 1024 && guestPort >= 1
    }

    var qemuArgument: String {
        "hostfwd=\(proto.rawValue):127.0.0.1:\(hostPort)-:\(guestPort)"
    }

    static let defaults: [PortForwardRule] = [
        PortForwardRule(id: UUID(), name: "ArchGlass VNC", proto: .tcp, hostPort: 5900, guestPort: 5900, enabled: true, locked: true),
        PortForwardRule(id: UUID(), name: "Audio PCM", proto: .tcp, hostPort: 4714, guestPort: 4714, enabled: true, locked: true),
        PortForwardRule(id: UUID(), name: "SSH", proto: .tcp, hostPort: 2222, guestPort: 22, enabled: false, locked: true),
        PortForwardRule(id: UUID(), name: "Dev HTTP", proto: .tcp, hostPort: 8080, guestPort: 8080, enabled: true, locked: false)
    ]
}

struct VMConfig: Equatable {
    var guestRAMMB: Int
    var vcpuCount: Int
    var tbCacheMB: Int
    var jitMode: JITMode
    var displayWidth: Int
    var displayHeight: Int
    var diskImageURL: URL
    var efiCodeURL: URL
    var efiVarsURL: URL
    var serialLogURL: URL
    var qmpSocketURL: URL
    var portForwards: [PortForwardRule]

    func buildQEMUArguments(shareDir: URL) -> [String] {
        let accelArg: String
        switch jitMode {
        case .jitTCG:
            accelArg = "tcg,tb-size=\(tbCacheMB),thread=multi,split-wx=on"
        case .tciFallback:
            accelArg = "tcg,tb-size=\(min(tbCacheMB, 256)),thread=single"
        }

        let activeForwards = portForwards
            .filter { $0.enabled && $0.isValid }
            .map { $0.qemuArgument }
            .joined(separator: ",")

        let netdev = activeForwards.isEmpty
            ? "user,id=net0,net=10.0.2.0/24,dhcpstart=10.0.2.15,dns=10.0.2.3"
            : "user,id=net0,net=10.0.2.0/24,dhcpstart=10.0.2.15,dns=10.0.2.3,\(activeForwards)"

        return [
            "qemu-system-aarch64",
            "-L", shareDir.appendingPathComponent("qemu").path,
            "-machine", "virt,highmem=on",
            "-cpu", "max,pauth-impdef=on",
            "-smp", "\(vcpuCount)",
            "-m", "\(guestRAMMB)",
            "-accel", accelArg,
            "-drive", "if=pflash,format=raw,unit=0,readonly=on,file=\(efiCodeURL.path)",
            "-drive", "if=pflash,format=raw,unit=1,file=\(efiVarsURL.path)",
            "-drive", "if=none,id=hd0,file=\(diskImageURL.path),format=qcow2,cache=writeback,discard=unmap",
            "-device", "virtio-blk-pci,drive=hd0,bootindex=1",
            "-device", "ramfb",
            "-device", "virtio-gpu-pci,xres=\(displayWidth),yres=\(displayHeight)",
            "-display", "none",
            "-netdev", netdev,
            "-device", "virtio-net-pci,netdev=net0,mac=52:54:00:12:34:56,romfile=\"\"",
            "-device", "virtio-keyboard-pci",
            "-device", "virtio-tablet-pci",
            "-device", "virtio-rng-pci",
            "-serial", "file:\(serialLogURL.path)",
            "-qmp", "unix:\(qmpSocketURL.path),server=on,wait=off",
            "-nodefaults",
            "-no-user-config"
        ]
    }
}
