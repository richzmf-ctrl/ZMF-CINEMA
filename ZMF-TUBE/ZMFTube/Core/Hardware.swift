import Foundation
import UIKit
import Metal
import MetalPerformanceShaders
import Accelerate
import CoreML
import os

struct HardwareSnapshot {
    var deviceModel: String
    var systemVersion: String
    var physicalMemory: UInt64
    var appAvailableMemory: Int
    var thermal: ProcessInfo.ThermalState
    var lowPower: Bool
    var batteryLevel: Float
    var batteryState: UIDevice.BatteryState
    var storageFree: Int64
    var storageTotal: Int64
    var gpuName: String
    var gpuWorkingSet: UInt64
    var supportsApple9: Bool

    var thermalText: String {
        switch thermal {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious — heavy jobs paused"
        case .critical: return "Critical — all jobs paused"
        @unknown default: return "Unknown"
        }
    }
    var batteryText: String {
        let pct = batteryLevel < 0 ? "Unknown" : "\(Int(batteryLevel * 100))%"
        let st: String
        switch batteryState {
        case .charging: st = "charging"
        case .full: st = "full"
        case .unplugged: st = "on battery"
        default: st = "unknown"
        }
        return "\(pct) (\(st))"
    }
    var isOnPower: Bool { batteryState == .charging || batteryState == .full }
}

enum Hardware {
    static var machineIdentifier: String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        return mirror.children.reduce("") { acc, el in
            guard let v = el.value as? Int8, v != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(v)))
        }
    }

    @MainActor
    static func snapshot() -> HardwareSnapshot {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        let dev = MTLCreateSystemDefaultDevice()
        return HardwareSnapshot(
            deviceModel: machineIdentifier,
            systemVersion: UIDevice.current.systemVersion,
            physicalMemory: ProcessInfo.processInfo.physicalMemory,
            appAvailableMemory: os_proc_available_memory(),
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            batteryLevel: UIDevice.current.batteryLevel,
            batteryState: UIDevice.current.batteryState,
            storageFree: v?.volumeAvailableCapacityForImportantUsage ?? 0,
            storageTotal: Int64(v?.volumeTotalCapacity ?? 0),
            gpuName: dev?.name ?? "No Metal device",
            gpuWorkingSet: dev?.recommendedMaxWorkingSetSize ?? 0,
            supportsApple9: dev?.supportsFamily(.apple9) ?? false)
    }

    struct BenchmarkResult {
        var gpuGFLOPS: Double
        var cpuGFLOPS: Double
        var coreMLNote: String
        var seconds: Double
        var thermalAfter: String
        var memoryAvailableAfter: Int
    }

    /// Real measurements: MPS matrix multiply on the GPU and vDSP matrix multiply on the CPU.
    static func runBenchmark() -> BenchmarkResult {
        let t0 = Date()
        var gpu = 0.0
        if let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() {
            let n = 2048
            let rowBytes = MPSMatrixDescriptor.rowBytes(forColumns: n, dataType: .float32)
            let desc = MPSMatrixDescriptor(rows: n, columns: n, rowBytes: rowBytes, dataType: .float32)
            if let a = device.makeBuffer(length: n * rowBytes, options: .storageModeShared),
               let b = device.makeBuffer(length: n * rowBytes, options: .storageModeShared),
               let c = device.makeBuffer(length: n * rowBytes, options: .storageModeShared) {
                let pa = a.contents().bindMemory(to: Float.self, capacity: n * n)
                let pb = b.contents().bindMemory(to: Float.self, capacity: n * n)
                for i in 0..<(n * n) { pa[i] = Float(i % 7) * 0.1; pb[i] = Float(i % 5) * 0.2 }
                let ma = MPSMatrix(buffer: a, descriptor: desc)
                let mb = MPSMatrix(buffer: b, descriptor: desc)
                let mc = MPSMatrix(buffer: c, descriptor: desc)
                let mm = MPSMatrixMultiplication(device: device, transposeLeft: false, transposeRight: false,
                                                 resultRows: n, resultColumns: n, interiorColumns: n, alpha: 1, beta: 0)
                // warm-up
                if let cb = queue.makeCommandBuffer() { mm.encode(commandBuffer: cb, leftMatrix: ma, rightMatrix: mb, resultMatrix: mc); cb.commit(); cb.waitUntilCompleted() }
                let iters = 8
                if let cb = queue.makeCommandBuffer() {
                    for _ in 0..<iters { mm.encode(commandBuffer: cb, leftMatrix: ma, rightMatrix: mb, resultMatrix: mc) }
                    cb.commit(); cb.waitUntilCompleted()
                    let dt = max(cb.gpuEndTime - cb.gpuStartTime, 1e-6)
                    gpu = 2.0 * Double(n * n * n) * Double(iters) / dt / 1e9
                }
            }
        }
        // CPU (Accelerate)
        let m = 512
        let x = [Float](repeating: 0.5, count: m * m), y = [Float](repeating: 0.25, count: m * m)
        var z = [Float](repeating: 0, count: m * m)
        let s = Date()
        let reps = 6
        for _ in 0..<reps { vDSP_mmul(x, 1, y, 1, &z, 1, vDSP_Length(m), vDSP_Length(m), vDSP_Length(m)) }
        let cpuDt = max(Date().timeIntervalSince(s), 1e-6)
        let cpu = 2.0 * Double(m * m * m) * Double(reps) / cpuDt / 1e9

        let note = "Neural Engine cannot be queried directly; it is used only through Core ML models with computeUnits = .all. No Core ML generation model is bundled in v0.2.0, so no ANE benchmark is reported."
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "Nominal"
        case .fair: thermal = "Fair"
        case .serious: thermal = "Serious"
        case .critical: thermal = "Critical"
        @unknown default: thermal = "Unknown"
        }
        return BenchmarkResult(gpuGFLOPS: gpu, cpuGFLOPS: cpu, coreMLNote: note,
                               seconds: Date().timeIntervalSince(t0), thermalAfter: thermal,
                               memoryAvailableAfter: os_proc_available_memory())
    }

    /// Load-tests a Core ML model file (.mlmodel / .mlpackage). Returns a human-readable report.
    static func loadTestCoreML(_ url: URL) async -> (ok: Bool, report: String) {
        let start = Date()
        do {
            let compiled = try await MLModel.compileModel(at: url)
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all
            let model = try await MLModel.load(contentsOf: compiled, configuration: cfg)
            let inputs = model.modelDescription.inputDescriptionsByName.keys.sorted().joined(separator: ", ")
            let outputs = model.modelDescription.outputDescriptionsByName.keys.sorted().joined(separator: ", ")
            return (true, String(format: "Compiled and loaded in %.1f s. Inputs: %@. Outputs: %@. Available memory after load: %@.",
                                 Date().timeIntervalSince(start), inputs, outputs,
                                 Int64(os_proc_available_memory()).byteString))
        } catch {
            return (false, "Core ML could not load this model: \(error.localizedDescription)")
        }
    }
}
