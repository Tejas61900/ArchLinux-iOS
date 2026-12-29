// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine
import Darwin
import UIKit

enum MemoryTier: Int {
    case gb4 = 4
    case gb6 = 6
    case gb8Plus = 8
}

struct GuestMemoryPlan: Equatable {
    let physicalBytes: UInt64
    let availableBytes: Int
    let tier: MemoryTier
    let hasIncreasedMemoryLimit: Bool
    let guestRAMMB: Int
    let tbCacheMB: Int
    let hostReserveMB: Int

    var physicalGB: Int {
        Int((Double(physicalBytes) / 1_073_741_824.0).rounded())
    }
}

@MainActor
final class JetsamGuardian: ObservableObject {
    enum WarningState: Equatable {
        case nominal
        case elevated(availableMB: Int)
        case criticalPaused(availableMB: Int)
    }

    @Published private(set) var availableMB: Int = 0
    @Published private(set) var residentMB: Int = 0
    @Published private(set) var warningState: WarningState = .nominal
    @Published private(set) var plan: GuestMemoryPlan = JetsamGuardian.computePlan()

    private var pollTask: Task<Void, Never>?
    private var warningObserver: NSObjectProtocol?

    static func computePlan(overrideGuestRAMMB: Int? = nil) -> GuestMemoryPlan {
        let phys = ProcessInfo.processInfo.physicalMemory
        let physGB = Int((Double(phys) / 1_073_741_824.0).rounded())
        let availBytes = os_proc_available_memory()
        let availMB = Int(availBytes / 1_048_576)
        let resident = currentResidentMB()
        let effectiveBudgetMB = resident + availMB

        let tier: MemoryTier = physGB >= 8 ? .gb8Plus : (physGB >= 6 ? .gb6 : .gb4)
        let entitled = effectiveBudgetMB > 3_500

        let (capMB, tbMB, reserveMB): (Int, Int, Int) = {
            switch tier {
            case .gb4:     return (entitled ? 1280 : 1024, 128, 512)
            case .gb6:     return (entitled ? 2048 : 1536, entitled ? 256 : 192, 768)
            case .gb8Plus: return (entitled ? 3072 : 2048, entitled ? 384 : 256, 1024)
            }
        }()

        let safeCeiling = max(512, availMB - reserveMB)
        let target = overrideGuestRAMMB.map { min($0, safeCeiling) } ?? min(capMB, safeCeiling)
        let aligned = max(512, (target / 256) * 256)

        return GuestMemoryPlan(
            physicalBytes: phys,
            availableBytes: availBytes,
            tier: tier,
            hasIncreasedMemoryLimit: entitled,
            guestRAMMB: aligned,
            tbCacheMB: tbMB,
            hostReserveMB: reserveMB
        )
    }

    func refreshPlan(overrideGuestRAMMB: Int? = nil) {
        plan = Self.computePlan(overrideGuestRAMMB: overrideGuestRAMMB)
        availableMB = Int(plan.availableBytes / 1_048_576)
        residentMB = Self.currentResidentMB()
    }

    func startMonitoring(onGracefulPause: @escaping () async -> Void) {
        stopMonitoring()
        warningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let freeMB = Int(os_proc_available_memory() / 1_048_576)
                self.availableMB = freeMB
                self.residentMB = Self.currentResidentMB()
                if freeMB < 256 {
                    self.warningState = .criticalPaused(availableMB: freeMB)
                    await onGracefulPause()
                } else {
                    self.warningState = .elevated(availableMB: freeMB)
                }
            }
        }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await MainActor.run {
                    guard let self else { return }
                    self.availableMB = Int(os_proc_available_memory() / 1_048_576)
                    self.residentMB = Self.currentResidentMB()
                }
            }
        }
    }

    func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
        if let observer = warningObserver {
            NotificationCenter.default.removeObserver(observer)
            warningObserver = nil
        }
    }

    nonisolated static func currentResidentMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Int(info.phys_footprint / 1_048_576)
    }
}
