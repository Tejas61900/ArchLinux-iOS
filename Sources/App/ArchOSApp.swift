// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

@main
struct ArchOSApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if coordinator.isInSession {
                    SessionView(coordinator: coordinator)
                } else if coordinator.isBootingSplash {
                    BootSplashView(
                        statusText: "Booting ArchGlass aarch64 (\(coordinator.jitManager.activeMode.badgeText))...",
                        dmesgLines: coordinator.qemuLauncher.consoleTail
                    )
                } else {
                    DashboardView(coordinator: coordinator)
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                coordinator.handleIncomingURL(url)
            }
            .onContinueUserActivity("dev.archos.ios.jit-ready") { _ in
                coordinator.handleScenePhaseChange(.active)
            }
            .onChange(of: scenePhase) { newPhase in
                coordinator.handleScenePhaseChange(newPhase)
            }
        }
    }
}
