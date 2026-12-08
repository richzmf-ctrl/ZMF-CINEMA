// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Render management (spec §22): persistent sequential queue, shot-level checkpointing (each
// job's output is committed to the production before the next starts), crash recovery
// (running → queued on launch), measured-resource gating, iOS background limits respected
// (BGProcessingTask + finite background time; suspended work is re-queued, never lost).

import BackgroundTasks
import Foundation
import UIKit
import ZMFCore

@MainActor
final class RenderQueue: ObservableObject {
    static let shared = RenderQueue()
    static let bgIdentifier = "com.zmfhollywood.ZMFMagoMobile.render"
    @Published private(set) var jobs: [RenderJob] = []
    @Published private(set) var running: UUID?
    @Published var paused = false
    @Published private(set) var waitingReason: String?
    private weak var store: StudioStore?
    private var worker: Task<Void, Never>?
    private var current: Task<Void, Error>?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    private var url: URL { AppPaths.root.appendingPathComponent("jobs.json") }

    init() {
        if let d = try? Data(contentsOf: url), let j = try? jsonDecoder.decode([RenderJob].self, from: d) {
            jobs = j.map { var x = $0; x.recoverAfterRestart(); return x }
        }
    }

    func attach(store: StudioStore) { self.store = store; ProductionDirector.shared.attach(store: store); kick() }

    private func persist() { try? AppPaths.write(try jsonEncoder.encode(jobs), to: url) }

    func enqueue(_ job: RenderJob) { jobs.append(job); persist(); kick() }

    /// Enqueue and wait until the job finishes (used by GREENLIGHT).
    func run(_ job: RenderJob) async -> RenderJob {
        enqueue(job)
        await withCheckedContinuation { c in waiters[job.id, default: []].append(c) }
        return jobs.first { $0.id == job.id } ?? job
    }

    func cancel(_ id: UUID) {
        if running == id { current?.cancel() }
        update(id) { $0.state = .cancelled }
        resolve(id)
    }
    func retry(_ id: UUID) { update(id) { $0.state = .queued; $0.message = ""; $0.progress = 0 }; kick() }
    func clearFinished() { jobs.removeAll { [.done, .cancelled].contains($0.state) }; persist() }

    func update(_ id: UUID, _ f: (inout RenderJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        f(&jobs[i])
        persist()
    }

    private func resolve(_ id: UUID) { for c in waiters[id] ?? [] { c.resume() }; waiters[id] = nil }

    func kick() {
        guard worker == nil, !paused else { return }
        worker = Task { [weak self] in await self?.loop(); self?.worker = nil }
    }

    private func loop() async {
        while !paused, let job = jobs.first(where: { $0.state == .queued }) {
            // Measured resource gating — wait rather than fail.
            let estimate = ProductionDirector.shared.memoryEstimate(for: job)
            DeviceMonitor.shared.refresh()
            switch ResourceGovernor.decide(peakMemoryMB: estimate, outputMB: 50, conditions: DeviceMonitor.shared.conditions, productionMode: DeviceMonitor.shared.productionMode) {
            case .proceed: waitingReason = nil
            case .wait(let why):
                waitingReason = why
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                // Unload models then re-check; if memory is still short after unload, proceed anyway once.
                await ResourceCoordinator.shared.releaseAll()
                DeviceMonitor.shared.refresh()
                if case .wait = ResourceGovernor.decide(peakMemoryMB: estimate, outputMB: 50, conditions: DeviceMonitor.shared.conditions, productionMode: DeviceMonitor.shared.productionMode) {
                    if DeviceMonitor.shared.conditions.thermal >= .serious { continue }
                }
            case .refuse(let why):
                update(job.id) { $0.state = .failed; $0.message = why }; resolve(job.id); continue
            }
            running = job.id
            update(job.id) { $0.state = .running; $0.attempts += 1; $0.message = "" }
            let started = Date()
            let id = job.id
            current = Task { try await ProductionDirector.shared.execute(job) { p in Task { @MainActor in RenderQueue.shared.update(id) { $0.progress = p } } } }
            do {
                try await current!.value
                let peak = DeviceMonitor.footprintMB()
                update(id) { $0.state = .done; $0.progress = 1; $0.finishedAt = Date(); $0.elapsedSeconds = Date().timeIntervalSince(started); $0.peakMemoryMB = max($0.peakMemoryMB, peak) }
            } catch is CancellationError {
                if jobs.first(where: { $0.id == id })?.state != .cancelled { update(id) { $0.state = .queued; $0.message = "Interrupted — will resume" } }
            } catch {
                update(id) { $0.state = .failed; $0.message = error.localizedDescription; $0.elapsedSeconds = Date().timeIntervalSince(started) }
            }
            running = nil
            current = nil
            if jobs.first(where: { $0.id == id })?.state != .queued { resolve(id) }
        }
        waitingReason = nil
        endBackgroundTime()
    }

    // MARK: Background execution within iOS limits

    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bgIdentifier, using: nil) { task in
            guard let t = task as? BGProcessingTask else { task.setTaskCompleted(success: false); return }
            Task { @MainActor in
                t.expirationHandler = { Task { @MainActor in RenderQueue.shared.checkpointAndSuspend() } }
                RenderQueue.shared.kick()
                while RenderQueue.shared.worker != nil { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                t.setTaskCompleted(success: true)
            }
        }
    }

    func didEnterBackground() {
        guard jobs.contains(where: { $0.state == .queued || $0.state == .running }) else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "ZMF render checkpoint") { [weak self] in
            Task { @MainActor in self?.checkpointAndSuspend() }
        }
        let req = BGProcessingTaskRequest(identifier: RenderQueue.bgIdentifier)
        req.requiresExternalPower = DeviceMonitor.shared.productionMode
        req.requiresNetworkConnectivity = false
        try? BGTaskScheduler.shared.submit(req)
    }

    /// iOS is suspending us: cancel the in-flight job (it is re-queued and restarts from its
    /// last committed checkpoint — completed shots are never redone).
    func checkpointAndSuspend() {
        current?.cancel()
        if let r = running { update(r) { $0.state = .queued; $0.message = "Suspended by iOS — will resume" } }
        endBackgroundTime()
    }

    func resumeIfPossible() { kick() }

    private func endBackgroundTime() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }
}
