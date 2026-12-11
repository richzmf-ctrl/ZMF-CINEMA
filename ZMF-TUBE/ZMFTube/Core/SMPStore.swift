import Foundation
import SwiftUI
import UIKit
#if canImport(ZMFEngine)
import ZMFEngine
#endif

// Lifesteal SMP — Season 1. The game itself runs in the ZMF Engine (Go, linked into the app): a real Minecraft
// Bedrock server world with client-less AI players. This file starts and stops it, gives each AI player a mind
// (personality, memory, goals, allies, rivals), feeds the POV renderer and records POV video.
// Nothing here scripts outcomes: kills, hearts and eliminations come only from the engine's events.

// MARK: - Engine bridge

/// Thin, thread-safe wrapper over the Go engine. When the framework is not linked every call is a no-op.
final class EngineBridge {
    static var isLinked: Bool {
        #if canImport(ZMFEngine)
        return true
        #else
        return false
        #endif
    }
    static var minecraftVersion: String {
        #if canImport(ZMFEngine)
        return ZmfMinecraftVersion()
        #else
        return "—"
        #endif
    }
    static var maxAIPlayers: Int {
        #if canImport(ZMFEngine)
        return ZmfMaxAIPlayers()
        #else
        return 10
        #endif
    }
    static var maxRecordings: Int {
        #if canImport(ZMFEngine)
        return ZmfMaxRecordings()
        #else
        return 6
        #endif
    }

    private let lock = NSLock()
    #if canImport(ZMFEngine)
    private var server: ZmfServer?
    private var current: ZmfServer? { lock.lock(); defer { lock.unlock() }; return server }
    #endif

    /// Returns an error message, or nil when the world is running.
    func start(dataDir: String, listen: String) -> String? {
        #if canImport(ZMFEngine)
        if current != nil { return nil }
        var err: NSError?
        let s = ZmfStart(dataDir, listen, &err)
        if let s {
            lock.lock(); server = s; lock.unlock()
            return nil
        }
        return err?.localizedDescription ?? "The engine did not start."
        #else
        return "The game engine is not part of this build."
        #endif
    }

    func stop() {
        #if canImport(ZMFEngine)
        lock.lock(); let s = server; server = nil; lock.unlock()
        s?.stop()
        #endif
    }

    func addAI(_ name: String, aggression: Double) -> String? {
        #if canImport(ZMFEngine)
        guard let s = current else { return "The server is not running." }
        do { try s.addAIPlayer(name, aggression: aggression); return nil } catch { return error.localizedDescription }
        #else
        return "The game engine is not part of this build."
        #endif
    }

    func removeAI(_ name: String) {
        #if canImport(ZMFEngine)
        current?.removeAIPlayer(name)
        #endif
    }

    func startRecording(_ name: String) -> String? {
        #if canImport(ZMFEngine)
        guard let s = current else { return "The server is not running." }
        do { try s.startRecording(name); return nil } catch { return error.localizedDescription }
        #else
        return "The game engine is not part of this build."
        #endif
    }

    func stopRecording(_ name: String) {
        #if canImport(ZMFEngine)
        current?.stopRecording(name)
        #endif
    }

    func revive(_ target: String, by: String) -> Bool {
        #if canImport(ZMFEngine)
        return current?.revive(target, by: by) ?? false
        #else
        return false
        #endif
    }

    @discardableResult func setGoal(_ name: String, _ goal: String) -> Bool {
        #if canImport(ZMFEngine)
        return current?.setGoal(name, goal: goal) ?? false
        #else
        return false
        #endif
    }

    @discardableResult func setAllies(_ name: String, _ allies: [String]) -> Bool {
        #if canImport(ZMFEngine)
        return current?.setAllies(name, csv: allies.joined(separator: ",")) ?? false
        #else
        return false
        #endif
    }

    @discardableResult func say(_ name: String, _ text: String) -> Bool {
        #if canImport(ZMFEngine)
        return current?.say(name, text: text) ?? false
        #else
        return false
        #endif
    }

    func snapshot() -> String {
        #if canImport(ZMFEngine)
        return current?.snapshot() ?? ""
        #else
        return ""
        #endif
    }

    func drainEvents() -> String {
        #if canImport(ZMFEngine)
        return current?.drainEvents() ?? ""
        #else
        return ""
        #endif
    }

    func pose(_ name: String) -> String {
        #if canImport(ZMFEngine)
        return current?.pose(name) ?? ""
        #else
        return ""
        #endif
    }

    func observe(_ name: String) -> String {
        #if canImport(ZMFEngine)
        return current?.observe(name) ?? ""
        #else
        return ""
        #endif
    }

    func blocks(_ name: String, radius: Int) -> String {
        #if canImport(ZMFEngine)
        return current?.blocks(name, radius: radius) ?? ""
        #else
        return ""
        #endif
    }
}

// MARK: - Saved data

struct SMPCreator: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var personality: String
    var aggression: Double = 0.5
    var loyalty: Double = 0.5
    var bravery: Double = 0.5
    var talkative: Double = 0.5
    var active: Bool = true
    var memory: [String] = []
    var goal: String = ""
    var allies: [String] = []
    var rivals: [String] = []
    var lastThought: String = ""
    var lastBrain: String = ""
    var voice: VoiceDNA?          // optional so earlier saved creators still load

    mutating func remember(_ line: String) {
        memory.append(line)
        if memory.count > 24 { memory.removeFirst(memory.count - 24) }
    }
}

struct SMPRow: Codable, Identifiable, Hashable {
    var name: String
    var hearts: Int
    var kills: Int
    var deaths: Int
    var eliminated: Bool
    var online: Bool
    var ai: Bool
    var recording: Bool
    var frames: Int
    var id: String { name }
}

struct SMPEvent: Codable, Identifiable, Hashable {
    var id = UUID()
    var time: Int64
    var kind: String
    var player: String
    var other: String?
    var text: String?
    var hearts: Int?
    private enum CodingKeys: String, CodingKey { case time, kind, player, other, text, hearts }

    var date: Date { Date(timeIntervalSince1970: Double(time) / 1000) }
    var line: String {
        switch kind {
        case "join": return "\(player) joined with \(hearts ?? 0) hearts"
        case "leave": return text == "eliminated" ? "\(player) left the season (eliminated)" : "\(player) left"
        case "kill": return "\(player) killed \(other ?? "?") and now has \(hearts ?? 0) hearts"
        case "death": return (other ?? "").isEmpty ? "\(player) died (\(hearts ?? 0) hearts left)" : "\(player) was slain by \(other ?? "?") (\(hearts ?? 0) hearts left)"
        case "eliminated": return "\(player) was ELIMINATED by \(other ?? "?")"
        case "revive": return "\(player) was revived by \(other ?? "?")"
        case "respawn": return "\(player) respawned"
        case "chat": return "<\(player)> \(text ?? "")"
        case "craft": return "\(player) crafted a \(text ?? "tool")"
        default: return "\(kind): \(player)"
        }
    }
    var symbol: String {
        switch kind {
        case "kill", "death": return "bolt.heart.fill"
        case "eliminated": return "xmark.octagon.fill"
        case "chat": return "bubble.left.fill"
        case "craft": return "hammer.fill"
        case "revive": return "cross.case.fill"
        default: return "person.fill"
        }
    }
}

struct SMPTake: Identifiable, Codable, Hashable {
    var id = UUID()
    var creator: String
    var videoID: UUID
    var date = Date()
    var seconds: Double
    var frames: Int
    var fps: Double
}

/// One saved SMP world (a season). Each has its own world folder, hearts, creators' memories and recordings.
struct SMPInfo: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var folder: String
    var created = Date()
    var ended = false
}

struct SMPIndex: Codable {
    var list: [SMPInfo]
    var currentID: UUID?
}

struct SMPState: Codable {
    var creators: [SMPCreator] = SMPState.defaultCreators
    var takes: [SMPTake] = []
    var events: [SMPEvent] = []
    var allowLAN: Bool = false
    var useLanguageModel: Bool = true
    var wasRunning: Bool = false

    static var defaultCreators: [SMPCreator] {
        func c(_ n: String, _ p: String, _ a: Double, _ l: Double, _ b: Double, _ t: Double) -> SMPCreator {
            SMPCreator(name: n, personality: p, aggression: a, loyalty: l, bravery: b, talkative: t)
        }
        return [
            c("EmberVoss", "Hot-headed duelist who loves a fair fight and trash talk, but respects anyone who beats her.", 0.9, 0.4, 0.9, 0.8),
            c("PixelMarlow", "Cheerful builder and peacemaker who wants everyone to team up and hates losing hearts.", 0.15, 0.9, 0.4, 0.9),
            c("NovaKestrel", "Calm strategist. Collects allies, keeps score of every betrayal and strikes when it is safe.", 0.55, 0.6, 0.6, 0.5),
            c("GrimTide", "Quiet hunter who trusts nobody and stalks the player with the most hearts.", 0.85, 0.15, 0.8, 0.2),
            c("JuniperAsh", "Nervous but kind explorer. Gathers resources, avoids fights and follows whoever protects her.", 0.2, 0.8, 0.25, 0.6),
            c("RookHollow", "Schemer who makes friends quickly and betrays them when they are weak.", 0.65, 0.2, 0.5, 0.7),
            c("ZedLantern", "Comedian of the server. Jokes constantly, picks silly fights and never holds a grudge.", 0.5, 0.5, 0.7, 1.0),
            c("MossyQuill", "Patient miner who wants to be left alone and remembers exactly who attacked first.", 0.3, 0.7, 0.5, 0.3),
            c("IronWren", "Honourable knight type. Protects weaker players and hunts anyone who betrays an ally.", 0.6, 0.95, 0.85, 0.5),
            c("SableFox", "Opportunist who hides, watches fights from a distance and finishes off whoever is left.", 0.7, 0.3, 0.35, 0.4)
        ]
    }
}

struct SMPObservation: Codable {
    struct Near: Codable {
        var name: String
        var distance: Int
        var hearts: Int
        var health: Int
        var weapon: String?
    }
    var name: String
    var hearts: Int
    var health: Int
    var weapon: String
    var inventory: [String: Int]
    var goal: String
    var allies: [String]
    var nearby: [Near]
}

struct BrainDecision {
    var goal: String?          // nil = keep the current goal
    var allies: [String]?      // nil = keep
    var say: String?
    var why: String
    var source: String
}

// MARK: - POV feed

/// Pulls poses (10×/s) and nearby blocks (about every 1.5 s) for every watched or recorded player.
final class POVFeed {
    private let bridge: EngineBridge
    private let world: POVWorld
    private let queue = DispatchQueue(label: "zmf.pov.feed", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var watched: [String] = []
    private var latest: [String: POVPose] = [:]
    private var haveBlocks = Set<String>()     // only touched on `queue`
    private var tick = 0

    init(bridge: EngineBridge, world: POVWorld) { self.bridge = bridge; self.world = world }

    func setWatched(_ names: [String]) {
        lock.lock(); watched = names; lock.unlock()
        world.keepRegions(for: Set(names))
        queue.async { self.haveBlocks.formIntersection(names) }
    }

    func pose(_ name: String) -> POVPose? { lock.lock(); defer { lock.unlock() }; return latest[name] }

    func start() {
        queue.async {
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 0.2, repeating: 0.1, leeway: .milliseconds(10))
            t.setEventHandler { [weak self] in self?.step() }
            t.resume()
            self.timer = t
        }
    }

    /// Returns only after the last engine call of the feed has finished.
    func stop() {
        queue.sync {
            self.timer?.cancel()
            self.timer = nil
            self.haveBlocks = []
        }
        lock.lock(); latest = [:]; lock.unlock()
    }

    private func step() {
        tick += 1
        lock.lock(); let names = watched; lock.unlock()
        let decoder = JSONDecoder()
        for (i, name) in names.enumerated() {
            let json = bridge.pose(name)
            if let data = json.data(using: .utf8), !json.isEmpty, let p = try? decoder.decode(POVPose.self, from: data) {
                world.apply(p)
                lock.lock(); latest[name] = p; lock.unlock()
                if !haveBlocks.contains(name) || (tick + i * 3) % 20 == 0 {
                    world.setBlocks(bridge.blocks(name, radius: POVWorld.viewRadius), for: name)
                    haveBlocks.insert(name)
                }
            } else {
                lock.lock(); latest[name] = nil; lock.unlock()
            }
        }
    }
}

// MARK: - Store

@MainActor
final class SMPStore: ObservableObject {
    static let shared = SMPStore()
    private static var indexURL: URL { AppPaths.data.appendingPathComponent("smps.json") }
    private static func stateURL(_ folder: String) -> URL {
        // The first season keeps its original file name so v0.2.0 build 13 data still loads.
        AppPaths.data.appendingPathComponent(folder == "season1" ? "smp.json" : "smp-\(folder).json")
    }
    private static func worldDir(_ folder: String) -> URL { AppPaths.root.appendingPathComponent("SMP/\(folder)", isDirectory: true) }
    private static func loadState(_ folder: String) -> SMPState {
        if let data = try? Data(contentsOf: stateURL(folder)), let st = try? JSONDecoder().decode(SMPState.self, from: data) { return st }
        return SMPState()
    }

    @Published var smps: [SMPInfo]
    @Published var currentID: UUID
    var current: SMPInfo { smps.first { $0.id == currentID } ?? smps[0] }
    var worldDir: URL { SMPStore.worldDir(current.folder) }

    @Published var state: SMPState { didSet { dirty = true } }
    @Published var rows: [SMPRow] = []
    @Published var running = false
    @Published var starting = false
    @Published var lastError: String?
    @Published var notice: String?
    @Published var liveName: String? { didSet { syncWatched() } }
    @Published var livePose: POVPose?
    @Published var recording: Set<String> = []
    @Published var takeFPS: [String: Double] = [:]
    @Published var autoDirector = false
    @Published var brainStatus = ""
    /// True while the admin live stream is on screen; chat is then spoken aloud in each creator's voice.
    @Published var liveOnScreen = false { didSet { if !liveOnScreen { VoiceEngine.shared.stopSpeaking() } } }
    @Published var speakChat = true

    let world = POVWorld()
    let bridge = EngineBridge()
    private lazy var feed = POVFeed(bridge: bridge, world: world)
    private lazy var filmer = POVFilmer(world: world)
    private let engineQ = DispatchQueue(label: "zmf.engine.calls", qos: .userInitiated)
    private var statusTask: Task<Void, Never>?
    private var brainTask: Task<Void, Never>?
    private var brainIndex = 0
    private var dirty = false
    private var recentChat: [String] = []

    private init() {
        var index = SMPIndex(list: [], currentID: nil)
        if let data = try? Data(contentsOf: SMPStore.indexURL), let i = try? JSONDecoder().decode(SMPIndex.self, from: data) { index = i }
        if index.list.isEmpty { index.list = [SMPInfo(name: "Lifesteal SMP — Season 1", folder: "season1")] }
        let cur = index.list.first { $0.id == index.currentID } ?? index.list[0]
        smps = index.list
        currentID = cur.id
        state = SMPStore.loadState(cur.folder)
    }

    func saveNow() {
        dirty = false
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: SMPStore.stateURL(current.folder), options: [.atomic])
        }
        if let data = try? JSONEncoder().encode(SMPIndex(list: smps, currentID: currentID)) {
            try? data.write(to: SMPStore.indexURL, options: [.atomic])
        }
    }

    // MARK: Several SMPs

    /// Opens another SMP. Only possible while no server is running.
    @discardableResult
    func select(_ id: UUID) -> Bool {
        if id == currentID { return true }
        guard !running, !starting, let info = smps.first(where: { $0.id == id }) else {
            notice = "Stop \(current.name) before opening another SMP. One world runs at a time."
            return false
        }
        saveNow()
        currentID = info.id
        state = SMPStore.loadState(info.folder)
        rows = []
        livePose = nil
        liveName = nil
        brainStatus = ""
        recentChat = []
        world.reset()
        saveNow()
        return true
    }

    /// Creates a new SMP with a fresh world. Creators keep their personalities but start with no memories.
    func createSMP(name: String, copyCreators: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var fresh = SMPState()
        if copyCreators {
            fresh.creators = state.creators.map { c in
                var n = SMPCreator(name: c.name, personality: c.personality, aggression: c.aggression, loyalty: c.loyalty,
                                   bravery: c.bravery, talkative: c.talkative)
                n.active = c.active
                n.voice = c.voice
                return n
            }
        }
        fresh.useLanguageModel = state.useLanguageModel
        let info = SMPInfo(name: trimmed, folder: UUID().uuidString.lowercased())
        if let data = try? JSONEncoder().encode(fresh) { try? data.write(to: SMPStore.stateURL(info.folder), options: [.atomic]) }
        smps.append(info)
        saveNow()
    }

    func renameSMP(_ id: UUID, to name: String) {
        guard let i = smps.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        smps[i].name = name.trimmingCharacters(in: .whitespaces)
        saveNow()
    }

    func setEnded(_ id: UUID, _ ended: Bool) {
        guard let i = smps.firstIndex(where: { $0.id == id }) else { return }
        smps[i].ended = ended
        saveNow()
    }

    /// Deletes an SMP: its world, hearts, memories and event history. Recordings already published stay on
    /// ZMF TUBE; unpublished recordings are deleted only when asked.
    func deleteSMP(_ id: UUID, deleteUnpublishedRecordings: Bool) {
        guard let info = smps.first(where: { $0.id == id }) else { return }
        if id == currentID && (running || starting) {
            notice = "Stop the server before deleting this SMP."
            return
        }
        let doomed = id == currentID ? state : SMPStore.loadState(info.folder)
        if deleteUnpublishedRecordings {
            for t in doomed.takes {
                guard let v = AppStore.shared.video(t.videoID), v.visibility != .published else { continue }
                if let f = AppPaths.media(v.fileName) { try? FileManager.default.removeItem(at: f) }
                AppStore.shared.db.videos.removeAll { $0.id == v.id }
            }
        }
        try? FileManager.default.removeItem(at: SMPStore.worldDir(info.folder))
        try? FileManager.default.removeItem(at: SMPStore.stateURL(info.folder))
        smps.removeAll { $0.id == id }
        if smps.isEmpty { smps = [SMPInfo(name: "Lifesteal SMP — Season 1", folder: UUID().uuidString.lowercased())] }
        if id == currentID {
            currentID = smps[0].id
            state = SMPStore.loadState(smps[0].folder)
            rows = []
            liveName = nil
            livePose = nil
            world.reset()
        }
        saveNow()
    }

    @discardableResult
    private func eng<T>(_ work: @escaping (EngineBridge) -> T) async -> T {
        let b = bridge
        return await withCheckedContinuation { c in engineQ.async { c.resume(returning: work(b)) } }
    }

    func row(_ name: String) -> SMPRow? { rows.first { $0.name == name } }
    var onlineNames: [String] { rows.filter { $0.online }.map { $0.name } }
    var brainMode: String {
        if !state.useLanguageModel { return "Instinct rules (language model switched off)" }
        return Jarvis.isAvailable ? "Apple on-device language model + instinct rules" : "Instinct rules only — \(Jarvis.availabilityDescription)"
    }

    // MARK: Server lifecycle

    func start() async {
        guard EngineBridge.isLinked, !running, !starting else { return }
        starting = true
        lastError = nil
        let dir = worldDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let listen = state.allowLAN ? "0.0.0.0:19132" : ""
        let path = dir.path
        if let err = await eng({ $0.start(dataDir: path, listen: listen) }) {
            lastError = err
            starting = false
            return
        }
        running = true
        starting = false
        state.wasRunning = true
        for c in state.creators where c.active { await join(c) }
        feed.start()
        await refresh()
        if liveName == nil { liveName = onlineNames.first }
        startLoops()
        saveNow()
    }

    /// Stops the world. Dragonfly saves the world and the engine saves hearts on the way down.
    func stop(resumeLater: Bool = false) async {
        guard running else { return }
        statusTask?.cancel(); statusTask = nil
        brainTask?.cancel(); brainTask = nil
        for name in recording { await stopRecording(name) }
        feed.stop()
        await eng { $0.stop() }
        running = false
        rows = rows.map { var r = $0; r.online = false; r.recording = false; return r }
        livePose = nil
        world.reset()
        state.wasRunning = resumeLater
        saveNow()
    }

    /// iOS suspends apps in the background, so the season is saved and stopped, then resumed on return.
    func appDidEnterBackground() {
        guard running else { return }
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "zmf.smp.save") {
            UIApplication.shared.endBackgroundTask(bg)
        }
        Task {
            await stop(resumeLater: true)
            UIApplication.shared.endBackgroundTask(bg)
        }
    }

    func appDidBecomeActive() {
        guard EngineBridge.isLinked, state.wasRunning, !running, !starting else { return }
        Task {
            await start()
            if running { notice = "The season was saved while the app was in the background and has now resumed. No game time passed while it was closed." }
        }
    }

    func resetSeason() {
        guard !running else { return }
        try? FileManager.default.removeItem(at: worldDir)
        rows = []
        state.events = []
        for i in state.creators.indices {
            state.creators[i].memory = []; state.creators[i].goal = ""; state.creators[i].allies = []
            state.creators[i].rivals = []; state.creators[i].lastThought = ""
        }
        saveNow()
    }

    // MARK: Creators

    private func join(_ c: SMPCreator) async {
        let name = c.name, aggression = c.aggression, goal = c.goal, allies = c.allies
        let err = await eng { b -> String? in
            if let e = b.addAI(name, aggression: aggression) { return e }
            b.setAllies(name, allies)
            b.setGoal(name, goal)
            return nil
        }
        if let err { brainStatus = "\(name): \(err)" }
    }

    static func validName(_ raw: String) -> String {
        String(raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }.prefix(16))
    }

    func addCreator(_ c: SMPCreator) {
        guard !c.name.isEmpty, !state.creators.contains(where: { $0.name.lowercased() == c.name.lowercased() }) else {
            notice = "That player name is empty or already used."
            return
        }
        state.creators.append(c)
        saveNow()
        if running && c.active { Task { await setActive(c.name, true) } }
    }

    func updateCreator(_ c: SMPCreator) {
        guard let i = state.creators.firstIndex(where: { $0.id == c.id }) else { return }
        state.creators[i] = c
        saveNow()
    }

    func deleteCreator(_ c: SMPCreator) {
        let name = c.name
        state.creators.removeAll { $0.id == c.id }
        saveNow()
        if running { Task { await eng { $0.removeAI(name) }; await refresh() } }
    }

    func setActive(_ name: String, _ on: Bool) async {
        guard let i = state.creators.firstIndex(where: { $0.name == name }) else { return }
        if on {
            let activeCount = state.creators.filter { $0.active && $0.name != name }.count
            guard activeCount < EngineBridge.maxAIPlayers else {
                notice = "This version runs at most \(EngineBridge.maxAIPlayers) AI players at once."
                return
            }
        }
        state.creators[i].active = on
        guard running else { return }
        if on {
            await join(state.creators[i])
        } else {
            if recording.contains(name) { await stopRecording(name) }
            await eng { $0.removeAI(name) }
        }
        await refresh()
    }

    func setGoalManually(_ name: String, _ goal: String) {
        guard let i = state.creators.firstIndex(where: { $0.name == name }) else { return }
        state.creators[i].goal = goal
        state.creators[i].lastThought = "Admin set this goal."
        state.creators[i].lastBrain = "admin"
        Task { await eng { $0.setGoal(name, goal) } }
    }

    func revive(_ target: String, by reviver: String) async {
        let ok = await eng { $0.revive(target, by: reviver) }
        if !ok {
            notice = "Revive failed. The reviver needs more than one heart and the target must be eliminated."
            return
        }
        if let c = state.creators.first(where: { $0.name == target }), c.active { await join(c) }
        await refresh()
    }

    // MARK: Live view and recording

    private func syncWatched() {
        var names = Array(recording).sorted()
        if let l = liveName, !names.contains(l) { names.insert(l, at: 0) }
        feed.setWatched(names)
    }

    func toggleRecording(_ name: String) async {
        if recording.contains(name) { await stopRecording(name) } else { await startRecording(name) }
    }

    func startRecording(_ name: String) async {
        guard running, !recording.contains(name) else { return }
        guard recording.count < EngineBridge.maxRecordings else {
            notice = "This version records at most \(EngineBridge.maxRecordings) points of view at once."
            return
        }
        if let err = await eng({ $0.startRecording(name) }) { notice = err; return }
        let url = AppPaths.media.appendingPathComponent("smp-\(name)-\(Int(Date().timeIntervalSince1970)).mp4")
        let f = filmer
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            f.start(name: name, url: url) { c.resume(returning: $0) }
        }
        guard ok else {
            await eng { $0.stopRecording(name) }
            notice = "The video writer could not start for \(name)."
            return
        }
        recording.insert(name)
        syncWatched()
    }

    func stopRecording(_ name: String) async {
        guard recording.contains(name) else { return }
        recording.remove(name)
        takeFPS[name] = nil
        await eng { $0.stopRecording(name) }
        let f = filmer
        let result = await withCheckedContinuation { (c: CheckedContinuation<POVTakeResult?, Never>) in
            f.stop(name: name) { c.resume(returning: $0) }
        }
        syncWatched()
        guard let r = result, r.ok else {
            notice = "No video was saved for \(name): \(result?.error ?? "no frames were drawn")."
            return
        }
        let info = await MediaImporter.inspect(r.url)
        let thumb = await MediaImporter.makeThumbnail(for: r.url, at: Swift.min(1, info.duration / 2))
        let stamp = DateFormatter.localizedString(from: r.url.creationDate ?? Date(), dateStyle: .medium, timeStyle: .short)
        let fps = r.seconds > 0 ? Double(r.frames) / r.seconds : 0
        var v = VideoItem(title: "\(name) — \(current.name) POV · \(stamp)")
        v.details = "First-person view of \(name), an AI player on \(current.name). Drawn by the ZMF Virtual POV Engine from real server gameplay (not captured from the Minecraft app)."
        v.fileName = r.url.lastPathComponent
        v.thumbnailFileName = thumb
        v.duration = info.duration
        v.width = info.width
        v.height = info.height
        v.origin = .gameplayRender
        v.provenance = Provenance(source: "ZMF Engine — \(current.name)", rights: .ownedOriginal,
                                  notes: "\(r.frames) frames, measured \(String(format: "%.1f", fps)) fps")
        v.channelID = AppStore.shared.ownerChannel?.id
        v.visibility = .privateVideo
        v.playbackSupported = info.playable && info.hasVideo
        AppStore.shared.db.videos.insert(v, at: 0)
        state.takes.insert(SMPTake(creator: name, videoID: v.id, seconds: info.duration, frames: r.frames, fps: fps), at: 0)
        saveNow()
    }

    func publishTake(_ take: SMPTake) {
        guard var v = AppStore.shared.video(take.videoID) else { return }
        v.visibility = .published
        v.releaseDate = Date()
        AppStore.shared.update(v)
    }

    func deleteTake(_ take: SMPTake) {
        if let v = AppStore.shared.video(take.videoID) {
            if let f = AppPaths.media(v.fileName) { try? FileManager.default.removeItem(at: f) }
            AppStore.shared.db.videos.removeAll { $0.id == v.id }
        }
        state.takes.removeAll { $0.id == take.id }
        saveNow()
    }

    // MARK: Loops

    private func startLoops() {
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.running else { continue }
                n += 1
                if let name = self.liveName { self.livePose = self.feed.pose(name) }
                if n % 4 == 0 { await self.refresh() }
                if n % 40 == 0, self.dirty { self.saveNow() }
            }
        }
        brainTask?.cancel()
        brainTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, self.running else { continue }
                await self.thinkNext()
            }
        }
    }

    func refresh() async {
        guard running else { return }
        let (snap, evs) = await eng { ($0.snapshot(), $0.drainEvents()) }
        if let d = snap.data(using: .utf8), let r = try? JSONDecoder().decode([SMPRow].self, from: d) { rows = r }
        if let d = evs.data(using: .utf8), let list = try? JSONDecoder().decode([SMPEvent].self, from: d), !list.isEmpty {
            for e in list { handle(e) }
            state.events.append(contentsOf: list)
            if state.events.count > 250 { state.events.removeFirst(state.events.count - 250) }
        }
        for name in recording {
            filmer.setHUD(hudState(for: name, pose: feed.pose(name)), for: name)
        }
        if !recording.isEmpty {
            let f = filmer
            let stats = await withCheckedContinuation { (c: CheckedContinuation<[String: Double], Never>) in
                f.stats { s in c.resume(returning: s.mapValues { $0.fps }) }
            }
            takeFPS = stats
        }
        if let l = liveName, !(row(l)?.online ?? false), let next = onlineNames.first { liveName = next }
    }

    func hudState(for name: String, pose p: POVPose?) -> POVHUDState {
        let hearts = Double(row(name)?.hearts ?? 10)
        return POVHUDState(name: name, hp: p?.hp ?? 0, maxHP: p?.max ?? hearts * 2, food: p?.food ?? 20,
                           hotbar: p?.hotbar ?? [], held: p?.held ?? "")
    }

    private func mind(_ name: String, _ change: (inout SMPCreator) -> Void) {
        guard let i = state.creators.firstIndex(where: { $0.name == name }) else { return }
        change(&state.creators[i])
    }

    /// Turns real engine events into the players' memories, grudges and broken alliances.
    private func handle(_ e: SMPEvent) {
        let other = e.other ?? ""
        switch e.kind {
        case "kill":
            mind(e.player) { $0.remember("I killed \(other) and stole a heart. I have \(e.hearts ?? 0) hearts.") }
            let betrayed = state.creators.first { $0.name == other }?.allies.contains(e.player) ?? false
            mind(other) { c in
                c.remember(betrayed ? "\(e.player), who I trusted as an ally, killed me and stole a heart." : "\(e.player) killed me and stole a heart.")
                c.allies.removeAll { $0 == e.player }
                if !c.rivals.contains(e.player) { c.rivals.append(e.player) }
            }
            if betrayed {
                let victimAllies = state.creators.first { $0.name == other }?.allies ?? []
                bridge.setAllies(other, victimAllies)
            }
            if autoDirector, running { liveName = e.player }
        case "death":
            if other.isEmpty { mind(e.player) { $0.remember("I died to the world and lost a heart. \(e.hearts ?? 0) left.") } }
        case "eliminated":
            for i in state.creators.indices where state.creators[i].name != e.player {
                state.creators[i].remember("\(e.player) was eliminated from the season by \(other).")
                state.creators[i].allies.removeAll { $0 == e.player }
                state.creators[i].rivals.removeAll { $0 == e.player }
                if state.creators[i].goal.hasSuffix(":\(e.player)") { state.creators[i].goal = "" }
            }
            mind(e.player) { $0.remember("I was eliminated by \(other).") }
        case "revive":
            mind(e.player) { c in
                c.remember("\(other) gave up a heart to revive me.")
                if !c.allies.contains(other) { c.allies.append(other) }
                c.rivals.removeAll { $0 == other }
            }
            mind(other) { $0.remember("I gave up a heart to revive \(e.player).") }
        case "craft":
            mind(e.player) { $0.remember("I crafted a \(e.text ?? "tool").") }
        case "chat":
            if liveOnScreen, speakChat, let i = state.creators.firstIndex(where: { $0.name == e.player }), let line = e.text {
                if state.creators[i].voice == nil { state.creators[i].voice = VoiceCasting.voice(index: i + 3) }
                if let v = state.creators[i].voice { VoiceEngine.shared.speakQueued(line, voice: v) }
            }
            recentChat.append("\(e.player): \(e.text ?? "")")
            if recentChat.count > 6 { recentChat.removeFirst(recentChat.count - 6) }
        default: break
        }
    }

    // MARK: Brains

    /// One player thinks at a time (round-robin), so only one language-model request ever runs.
    private func thinkNext() async {
        let online = state.creators.filter { c in c.active && (row(c.name)?.online ?? false) }
        guard !online.isEmpty else { return }
        brainIndex = (brainIndex + 1) % online.count
        let c = online[brainIndex]
        let name = c.name
        let text = await eng { $0.observe(name) }
        guard let data = text.data(using: .utf8), let obs = try? JSONDecoder().decode(SMPObservation.self, from: data) else { return }

        var decision = SMPBrain.instinct(c, obs)
        let hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
        if state.useLanguageModel, Jarvis.isAvailable, !hot {
            let known = rows.filter { !$0.eliminated && $0.name != name }.map { $0.name }
            do {
                let reply = try await Jarvis.respond(instructions: SMPBrain.instructions(for: c),
                                                     prompt: SMPBrain.prompt(c, obs, chat: recentChat, standings: rows))
                if let d = SMPBrain.parse(reply, known: known) { decision = d }
            } catch {
                brainStatus = "Language model: \(error.localizedDescription) — using instinct rules."
            }
        }
        guard running else { return }
        await apply(decision, to: name)
    }

    private func apply(_ d: BrainDecision, to name: String) async {
        guard let i = state.creators.firstIndex(where: { $0.name == name }) else { return }
        var c = state.creators[i]
        if let g = d.goal { c.goal = g }
        if let a = d.allies {
            let added = a.filter { !c.allies.contains($0) }
            for n in added { c.remember("I decided to treat \(n) as an ally.") }
            c.allies = a
            c.rivals.removeAll { a.contains($0) }
        }
        if c.goal.hasPrefix("hunt:") {
            let target = String(c.goal.dropFirst(5))
            if c.allies.contains(target) {
                c.allies.removeAll { $0 == target }
                c.remember("I turned on my ally \(target).")
            }
        }
        c.lastThought = d.why
        c.lastBrain = d.source
        state.creators[i] = c
        let goal = c.goal, allies = c.allies
        let quiet = Double.random(in: 0...1) > 0.25 + c.talkative * 0.7
        let say: String? = quiet ? nil : d.say
        await eng { b -> Void in
            b.setAllies(name, allies)
            b.setGoal(name, goal)
            if let s = say { b.say(name, s) }
        }
        brainStatus = "\(name) (\(d.source)): \(d.why)"
    }
}

// MARK: - Decision making

enum SMPBrain {
    static func instructions(for c: SMPCreator) -> String {
        """
        You are \(c.name), a player on a Minecraft Lifesteal SMP server. Rules: killing a player steals one of their hearts; \
        a player at 0 hearts is eliminated from the season; a player can give up a heart to revive someone.
        Your personality: \(c.personality)
        Traits from 0 to 1 — aggression \(fmt(c.aggression)), loyalty \(fmt(c.loyalty)), bravery \(fmt(c.bravery)).
        You choose strategy only. Your body walks, fights, flees, gathers wood and crafts on its own.
        Stay in character and let your memories shape your choices. Reply with exactly four lines and nothing else:
        GOAL: none | gather | hide | hunt:<player name> | follow:<player name>
        ALLIES: comma-separated player names you will not attack, or none
        SAY: one short in-character chat message to the server, or nothing
        WHY: one short sentence explaining your choice
        """
    }

    static func prompt(_ c: SMPCreator, _ o: SMPObservation, chat: [String], standings: [SMPRow]) -> String {
        var lines: [String] = []
        lines.append("You have \(o.hearts) hearts and \(o.health) health. Weapon in hand: \(o.weapon.isEmpty ? "none (fists)" : o.weapon).")
        if !o.inventory.isEmpty { lines.append("Inventory: " + o.inventory.map { "\($0.value) \($0.key)" }.sorted().joined(separator: ", ")) }
        lines.append("Current goal: \(o.goal.isEmpty ? "none" : o.goal). Allies: \(o.allies.isEmpty ? "none" : o.allies.joined(separator: ", ")). Rivals: \(c.rivals.isEmpty ? "none" : c.rivals.joined(separator: ", ")).")
        if o.nearby.isEmpty {
            lines.append("Nobody is near you.")
        } else {
            lines.append("Players near you: " + o.nearby.map { "\($0.name) (\($0.distance) blocks away, \($0.hearts) hearts, \($0.health) health, \(($0.weapon ?? "").isEmpty ? "unarmed" : $0.weapon!))" }.joined(separator: "; "))
        }
        let board = standings.filter { !$0.eliminated && $0.name != c.name }.map { "\($0.name) \($0.hearts)" }.joined(separator: ", ")
        if !board.isEmpty { lines.append("Hearts of the other players alive: \(board).") }
        if !c.memory.isEmpty { lines.append("Your memories, oldest first:\n- " + c.memory.suffix(10).joined(separator: "\n- ")) }
        if !chat.isEmpty { lines.append("Recent server chat:\n" + chat.joined(separator: "\n")) }
        lines.append("What do you do now?")
        return lines.joined(separator: "\n")
    }

    private static func fmt(_ v: Double) -> String { String(format: "%.1f", v) }

    private static func canonical(_ raw: String, known: [String]) -> String? {
        let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: " <>\"'.`*")).lowercased()
        return known.first { $0.lowercased() == t }
    }

    /// Reads the four-line reply. Anything that names an unknown player or an unknown goal is ignored.
    static func parse(_ reply: String, known: [String]) -> BrainDecision? {
        var d = BrainDecision(goal: nil, allies: nil, say: nil, why: "", source: "language model")
        var found = false
        for raw in reply.split(whereSeparator: { $0.isNewline }) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " *-•\t"))
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "goal":
                let v = value.lowercased()
                if v.hasPrefix("none") { d.goal = ""; found = true }
                else if v.hasPrefix("gather") { d.goal = "gather"; found = true }
                else if v.hasPrefix("hide") { d.goal = "hide"; found = true }
                else if v.hasPrefix("hunt") || v.hasPrefix("follow") {
                    let verb = v.hasPrefix("hunt") ? "hunt" : "follow"
                    let rest = value.dropFirst(verb.count).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                    if let n = canonical(rest, known: known) { d.goal = "\(verb):\(n)"; found = true }
                }
            case "allies":
                if value.lowercased().hasPrefix("none") || value.isEmpty { d.allies = [] }
                else {
                    var names: [String] = []
                    for part in value.split(separator: ",") {
                        if let n = canonical(String(part), known: known), !names.contains(n) { names.append(n) }
                    }
                    d.allies = Array(names.prefix(3))
                }
            case "say":
                let s = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” "))
                let low = s.lowercased()
                if !s.isEmpty, low != "nothing", low != "none", low != "nothing." { d.say = String(s.prefix(140)) }
            case "why":
                d.why = String(value.prefix(200))
            default: break
            }
        }
        guard found else { return nil }
        if d.why.isEmpty { d.why = "No reason given." }
        return d
    }

    /// Rule-based fallback used when no language model is available (or the phone is hot). It never chats.
    static func instinct(_ c: SMPCreator, _ o: SMPObservation) -> BrainDecision {
        func out(_ goal: String, _ why: String, allies: [String]? = nil) -> BrainDecision {
            BrainDecision(goal: goal, allies: allies, say: nil, why: why, source: "instinct rules")
        }
        if o.hearts <= 3 && c.bravery < 0.75 { return out("hide", "I am down to \(o.hearts) hearts, so I am staying out of sight.") }
        if o.weapon.isEmpty { return out("gather", "I have no weapon yet, so I am gathering wood to craft one.") }
        let enemies = o.nearby.filter { !o.allies.contains($0.name) }
        if let rival = enemies.first(where: { c.rivals.contains($0.name) }), c.bravery + c.aggression > 0.9 {
            return out("hunt:\(rival.name)", "\(rival.name) attacked me before and is close. Time for revenge.")
        }
        if c.loyalty > 0.6, o.allies.isEmpty, let friend = enemies.first(where: { !c.rivals.contains($0.name) && $0.hearts <= o.hearts + 2 }), c.aggression < 0.6 {
            return out("follow:\(friend.name)", "I would rather team up with \(friend.name) than fight alone.", allies: [friend.name])
        }
        if c.aggression > 0.6, let weakest = enemies.min(by: { $0.health + $0.hearts * 2 < $1.health + $1.hearts * 2 }) {
            return out("hunt:\(weakest.name)", "\(weakest.name) looks like the easiest heart to take.")
        }
        if let ally = o.allies.first, c.loyalty > 0.5 { return out("follow:\(ally)", "Sticking close to my ally \(ally).") }
        return out("", "Nothing urgent. Exploring and staying alert.")
    }
}

private extension URL {
    var creationDate: Date? { (try? resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}
