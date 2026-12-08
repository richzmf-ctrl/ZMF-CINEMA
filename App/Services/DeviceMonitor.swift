// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Measured device conditions (spec §22): thermal state, Low Power Mode, battery, charging,
// memory actually available to this process (os_proc_available_memory) and free storage.

import Foundation
import Network
import UIKit
import os
import ZMFCore

@MainActor
final class DeviceMonitor: ObservableObject {
    static let shared = DeviceMonitor()
    @Published private(set) var conditions = DeviceConditions(thermal: .nominal, lowPowerMode: false, batteryLevel: nil, charging: false, availableMemoryMB: 0, freeStorageMB: 0)
    @Published private(set) var networkReachable = false
    @Published var productionMode = UserDefaults.standard.bool(forKey: "productionMode") { didSet { UserDefaults.standard.set(productionMode, forKey: "productionMode") } }
    private let path = NWPathMonitor()
    private var timer: Timer?

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        path.pathUpdateHandler = { [weak self] p in Task { @MainActor in self?.networkReachable = p.status == .satisfied } }
        path.start(queue: DispatchQueue(label: "zmf.netmon"))
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let t: ThermalLevel
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: t = .nominal
        case .fair: t = .fair
        case .serious: t = .serious
        case .critical: t = .critical
        @unknown default: t = .fair
        }
        let level = UIDevice.current.batteryLevel
        let state = UIDevice.current.batteryState
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        conditions = DeviceConditions(thermal: t, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                      batteryLevel: level < 0 ? nil : Double(level), charging: state == .charging || state == .full,
                                      availableMemoryMB: Double(os_proc_available_memory()) / 1_048_576,
                                      freeStorageMB: Double(free) / 1_048_576)
    }

    /// Resident memory of this process (phys_footprint), for benchmarks.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    var thermalLabel: String {
        switch conditions.thermal { case .nominal: "Nominal"; case .fair: "Fair"; case .serious: "Serious"; case .critical: "Critical" }
    }
}
