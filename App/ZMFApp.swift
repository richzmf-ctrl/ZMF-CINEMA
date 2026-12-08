// ZMF Hollywood Studios — Mago Mobile Edition V0.1.0
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
// Based on Mago Studio (https://github.com/MagoStudio/MagoStudio), AGPL-3.0-only.
// Source code for this build is available at https://github.com/richzmf-ctrl/ZMF-CINEMA

import BackgroundTasks
import SwiftUI
import ZMFCore

@main
struct ZMFApp: App {
    @StateObject private var store = StudioStore()
    @StateObject private var models = ModelManager.shared
    @StateObject private var device = DeviceMonitor.shared
    @StateObject private var gate = NetworkGate.shared
    @StateObject private var queue = RenderQueue.shared
    @Environment(\.scenePhase) private var phase

    init() {
        RenderQueue.registerBackgroundTask()
        UINavigationBar.appearance().largeTitleTextAttributes = [.foregroundColor: UIColor(Theme.gold), .font: UIFont(name: "Georgia-Bold", size: 32) ?? .boldSystemFont(ofSize: 32)]
        UINavigationBar.appearance().titleTextAttributes = [.foregroundColor: UIColor(Theme.goldLight)]
    }

    var body: some SwiftUI.Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(models)
                .environmentObject(device)
                .environmentObject(gate)
                .environmentObject(queue)
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
                .task { queue.attach(store: store) }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { queue.didEnterBackground() }
            if newPhase == .active { queue.resumeIfPossible() }
        }
    }
}
