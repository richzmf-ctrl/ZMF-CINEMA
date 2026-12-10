import Foundation
import BackgroundTasks
import UIKit
import UserNotifications

enum LocalNotifier {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
    static func post(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}

final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}

/// ZMF CHRONOS Mobile — persistent, checkpointed, one-heavy-job-at-a-time production queue.
@MainActor
final class JobRunner: ObservableObject {
    static let shared = JobRunner()
    nonisolated static let bgIdentifier = "com.zmfstudios.zmftube.production"

    @Published var runningJobID: UUID?
    @Published var conditionMessage: String = ""
    @Published var studioMode = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = studioMode }
    }
    private var token = CancelToken()
    private var loopActive = false
    private var watchdog: Task<Void, Never>?

    var store: AppStore { AppStore.shared }

    // MARK: Background registration

    nonisolated static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bgIdentifier, using: nil) { task in
            guard let processing = task as? BGProcessingTask else { task.setTaskCompleted(success: false); return }
            Task { @MainActor in JobRunner.shared.runInBackground(processing) }
        }
    }

    func scheduleBackgroundIfNeeded() {
        guard store.db.jobs.contains(where: { $0.state == .queued || $0.state == .waiting }) else { return }
        let req = BGProcessingTaskRequest(identifier: Self.bgIdentifier)
        req.requiresExternalPower = store.db.settings.overnightRequiresPower || store.db.settings.productionMode == .overnight
        req.requiresNetworkConnectivity = false
        do { try BGTaskScheduler.shared.submit(req) } catch { conditionMessage = "Background scheduling unavailable: \(error.localizedDescription)" }
    }

    private func runInBackground(_ task: BGProcessingTask) {
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                self?.token.cancel()
                self?.conditionMessage = "iOS ended background time; progress saved — will resume later."
            }
        }
        Task { @MainActor in
            await self.drainQueue()
            task.setTaskCompleted(success: true)
            self.scheduleBackgroundIfNeeded()
        }
    }

    // MARK: Queue API

    @discardableResult
    func enqueue(_ kind: JobKind, title: String, target: UUID? = nil, secondary: UUID? = nil, priority: Int = 1) -> ProductionJob {
        var j = ProductionJob(kind: kind, title: title)
        j.targetID = target
        j.secondaryID = secondary
        j.priority = priority
        store.db.jobs.append(j)
        kick()
        return j
    }

    func kick() {
        startWatchdog()
        guard !loopActive else { return }
        Task { await drainQueue() }
    }

    func pause(_ id: UUID) {
        if runningJobID == id { token.cancel() }
        mutate(id) { $0.state = .paused; $0.message = "Paused by you." }
    }
    func resume(_ id: UUID) { mutate(id) { $0.state = .queued; $0.message = "" }; kick() }
    func retry(_ id: UUID) { mutate(id) { $0.state = .queued; $0.progress = 0; $0.message = "" }; kick() }
    func remove(_ id: UUID) {
        if runningJobID == id { token.cancel() }
        store.db.jobs.removeAll { $0.id == id }
    }
    func clearFinished() { store.db.jobs.removeAll { $0.state == .done } }

    private func mutate(_ id: UUID, _ f: (inout ProductionJob) -> Void) {
        if let i = store.db.jobs.firstIndex(where: { $0.id == id }) { f(&store.db.jobs[i]) }
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self else { return }
                if !self.loopActive && self.store.db.jobs.contains(where: { $0.state == .waiting || $0.state == .queued }) {
                    await self.drainQueue()
                }
            }
        }
    }

    /// Returns nil when safe, otherwise the real reason the job cannot run now.
    func blockingReason(for kind: JobKind) -> String? {
        let hw = Hardware.snapshot()
        let s = store.db.settings
        if hw.thermal == .critical { return "iPhone thermal state is critical. Waiting for it to cool." }
        if hw.thermal == .serious && kind != .benchmark { return "iPhone is hot (thermal state: serious). Heavy work paused until it cools." }
        if !hw.isOnPower && hw.batteryLevel >= 0 && Int(hw.batteryLevel * 100) < s.minBatteryPercent {
            return "Battery below your \(s.minBatteryPercent)% limit and not charging."
        }
        if s.productionMode == .overnight && s.overnightRequiresPower && !hw.isOnPower {
            return "Overnight Studio mode waits for external power."
        }
        if hw.storageFree < 1_000_000_000 { return "Less than 1 GB of free storage." }
        let used = AppPaths.directorySize(AppPaths.root)
        if Double(used) > s.storageLimitGB * 1_000_000_000 { return "ZMF TUBE has reached your \(Int(s.storageLimitGB)) GB storage limit." }
        if s.productionMode == .batterySaver && (kind == .assembleEpisode || kind == .analyzeVideo) && !hw.isOnPower {
            return "Battery Saver mode defers heavy video work until the iPhone is charging."
        }
        return nil
    }

    func drainQueue() async {
        guard !loopActive else { return }
        loopActive = true
        token = CancelToken()
        defer { loopActive = false; runningJobID = nil }
        while true {
            let candidates = store.db.jobs.filter { $0.state == .queued || $0.state == .waiting }
                .sorted { ($0.priority, $1.createdAt) > ($1.priority, $0.createdAt) }
            guard let next = candidates.first else { conditionMessage = ""; return }
            if let reason = blockingReason(for: next.kind) {
                for c in candidates { mutate(c.id) { $0.state = .waiting; $0.message = reason } }
                conditionMessage = reason
                return
            }
            conditionMessage = ""
            if token.isCancelled { return }
            await run(next)
            if token.isCancelled { return }
        }
    }

    private func run(_ job: ProductionJob) async {
        runningJobID = job.id
        mutate(job.id) { $0.state = .running; $0.startedAt = Date(); $0.attempts += 1; $0.message = "Starting…" }
        let started = Date()
        let tok = token
        let progress: @MainActor (Double, String) -> Void = { [weak self] p, msg in
            self?.mutate(job.id) { $0.progress = p; $0.message = msg }
        }
        do {
            let summary = try await execute(job, progress: progress, cancelled: { tok.isCancelled })
            mutate(job.id) { $0.state = .done; $0.progress = 1; $0.finishedAt = Date(); $0.message = summary }
            let dt = Date().timeIntervalSince(started)
            let key = job.kind.rawValue
            let old = store.db.settings.jobAverages[key] ?? dt
            store.db.settings.jobAverages[key] = old * 0.7 + dt * 0.3
            store.notify("\(job.kind.rawValue) finished", "\(job.title): \(summary)")
        } catch {
            if tok.isCancelled {
                mutate(job.id) { if $0.state == .running { $0.state = .queued; $0.message = "Interrupted — will resume from the last checkpoint." } }
            } else {
                mutate(job.id) { $0.state = .failed; $0.finishedAt = Date(); $0.message = error.localizedDescription }
                store.notify("\(job.kind.rawValue) failed", "\(job.title): \(error.localizedDescription)")
            }
        }
        runningJobID = nil
    }

    // MARK: Executors

    private func execute(_ job: ProductionJob, progress: @escaping @MainActor (Double, String) -> Void,
                         cancelled: @escaping () -> Bool) async throws -> String {
        switch job.kind {
        case .analyzeVideo:
            guard let v = store.video(job.targetID) else { throw JobError.missing("source video") }
            let manifest = try await VideoAnalyzer.analyze(video: v, progress: progress, isCancelled: cancelled)
            store.db.manifests.removeAll { $0.videoID == v.id }
            store.db.manifests.append(manifest)
            let flagged = manifest.shots.filter { $0.needsReview }.count
            return "\(manifest.shots.count) shots in \(Set(manifest.shots.map { $0.sceneIndex }).count) scenes; \(flagged) flagged for review. \(manifest.transcriptionNote)"

        case .extractPerformance:
            guard var actor = store.actor(job.targetID),
                  let ri = actor.performance.references.firstIndex(where: { $0.id == job.secondaryID }) else { throw JobError.missing("performance reference") }
            let ref = actor.performance.references[ri]
            let url = AppPaths.references.appendingPathComponent(ref.videoFileName)
            let r = try await PerformanceExtractor.extract(videoURL: url, progress: { p in progress(p, "Reading body pose…") }, isCancelled: cancelled)
            actor = store.actor(job.targetID) ?? actor
            if let idx = actor.performance.references.firstIndex(where: { $0.id == ref.id }) {
                actor.performance.references[idx].poseFileName = r.poseFile
                actor.performance.references[idx].descriptors = r.descriptors
            }
            store.update(actor)
            return "\(r.descriptors.framesWithBody)/\(r.descriptors.framesAnalyzed) frames with a body pose. \(r.descriptors.summary)."

        case .renderDialogue:
            guard var prod = store.production(job.targetID),
                  let ei = prod.episodes.firstIndex(where: { $0.id == job.secondaryID }) else { throw JobError.missing("episode") }
            var rendered = 0, total = 0, fallback = 0
            for si in prod.episodes[ei].shots.indices {
                for li in prod.episodes[ei].shots[si].dialogue.indices {
                    total += 1
                    if cancelled() { throw AnalysisError.cancelled }
                    let line = prod.episodes[ei].shots[si].dialogue[li]
                    if line.audioFileName != nil { continue }
                    // The series cast list decides whose voice a character has, in every episode.
                    let actor = store.castActor(forCharacter: line.characterID, in: prod)
                    let voice = actor?.voice ?? VoiceDNA()
                    if voice.kind == .none || voice.kind == .clonedModel { fallback += 1 }
                    let (name, dur) = try await SpeechFileRenderer.renderLine(line.text, voice: voice)
                    prod.episodes[ei].shots[si].dialogue[li].audioFileName = name
                    prod.episodes[ei].shots[si].dialogue[li].audioDuration = dur
                    rendered += 1
                    progress(Double(rendered) / Double(max(1, total)), "Voiced \(rendered) lines")
                    // checkpoint every line
                    if let latest = store.production(prod.id), latest.episodes.indices.contains(ei) {
                        var merged = latest
                        merged.episodes[ei].shots = prod.episodes[ei].shots
                        store.update(merged)
                        prod = merged
                    }
                }
            }
            var note = "Rendered \(rendered) of \(total) lines with on-device Apple speech synthesis (not voice cloning)."
            if fallback > 0 { note += " \(fallback) lines used a default system voice because no compatible voice was assigned." }
            return note

        case .assembleEpisode:
            guard let prod = store.production(job.targetID),
                  let ep = prod.episodes.first(where: { $0.id == job.secondaryID }) else { throw JobError.missing("episode") }
            var clips: [TimelineClip] = []
            var cues: [(start: Double, end: Double, text: String)] = []
            var t = 0.0
            var missing = 0
            for shot in ep.shots {
                guard let file = shot.clipFileName else { missing += 1; continue }
                let url = AppPaths.media.appendingPathComponent(file)
                var clip = TimelineClip(url: url, trimStart: shot.trimStart, trimEnd: shot.trimEnd)
                clip.keepSourceAudio = shot.dialogue.allSatisfy { $0.audioFileName == nil }
                var offset = 0.2
                for line in shot.dialogue {
                    if let a = line.audioFileName {
                        clip.dialogue.append((AppPaths.audio.appendingPathComponent(a), offset))
                        cues.append((t + offset, t + offset + max(line.audioDuration, 1), "\(line.speaker): \(line.text)"))
                        offset += max(line.audioDuration, 1) + 0.25
                    }
                }
                let info = await MediaImporter.inspect(url)
                let clipLen = (shot.trimEnd > 0 ? shot.trimEnd : info.duration) - shot.trimStart
                t += max(0, clipLen)
                clips.append(clip)
            }
            guard !clips.isEmpty else { throw AssemblyError.nothingToAssemble }
            progress(0.2, "Assembling \(clips.count) shots…")
            let base = "S\(ep.season)E\(ep.number)-\(UUID().uuidString.prefix(6))"
            let out = try await Assembler.assemble(clips: clips, music: nil, aspect: prod.aspect, outputName: base)
            progress(0.85, "Adding to ZMF TUBE…")
            _ = Assembler.writeSRT(cues, name: base)
            var prov = Provenance()
            prov.source = "Assembled in ZMF TUBE from \(clips.count) shots (\(missing) shots skipped: no footage)."
            prov.rights = prod.rightsConfirmed ? .authorized : .ownedOriginal
            var v = try await MediaImporter.importVideo(from: out, title: "\(prod.title) — S\(ep.season)E\(ep.number) \(ep.title)",
                                                        origin: .edited, provenance: prov, channelID: prod.channelID,
                                                        visibility: .privateVideo, move: true)
            v.productionID = prod.id
            v.season = ep.season
            v.episode = ep.number
            v.details = ep.logline
            store.update(v)
            if var p2 = store.production(prod.id), let i = p2.episodes.firstIndex(where: { $0.id == ep.id }) {
                p2.episodes[i].exportedVideoID = v.id
                p2.episodes[i].lastExportNote = "Exported \(Date().formatted()) · \(clips.count) shots, \(missing) without footage."
                store.update(p2)
            }
            return "Exported \(v.duration.timecode) MP4 (\(clips.count) shots, \(missing) skipped without footage). Saved privately to your library."

        case .generateVideo:
            throw JobError.noVideoModel

        case .adaptBook:
            return try await runAdaptation(planID: job.targetID, progress: progress, cancelled: cancelled)

        case .benchmark:
            progress(0.1, "Running GPU and CPU benchmark…")
            let r = await Task.detached(priority: .userInitiated) { Hardware.runBenchmark() }.value
            let text = String(format: "GPU (Metal/MPS) %.0f GFLOPS · CPU (Accelerate) %.1f GFLOPS · %.1f s · thermal %@ · %@ available to app",
                              r.gpuGFLOPS, r.cpuGFLOPS, r.seconds, r.thermalAfter, Int64(r.memoryAvailableAfter).byteString)
            store.db.settings.lastBenchmark = text + "\n" + r.coreMLNote
            return text
        }
    }
}

enum JobError: LocalizedError {
    case missing(String), noVideoModel
    var errorDescription: String? {
        switch self {
        case .missing(let w): return "The \(w) for this job no longer exists."
        case .noVideoModel: return "No compatible on-device neural video generation model is integrated in ZMF TUBE v0.1.1. Nothing was generated, and no photos or slideshows were substituted. See Model Manager → Video generation."
        }
    }
}
