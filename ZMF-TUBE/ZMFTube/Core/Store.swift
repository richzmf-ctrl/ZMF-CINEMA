import Foundation
import SwiftUI
import UIKit

enum AppPaths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ZMFTube", isDirectory: true)
    }()
    static var data: URL { root.appendingPathComponent("Data", isDirectory: true) }
    static var media: URL { root.appendingPathComponent("Media", isDirectory: true) }
    static var thumbs: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    static var audio: URL { root.appendingPathComponent("Audio", isDirectory: true) }
    static var references: URL { root.appendingPathComponent("ActorVault", isDirectory: true) }
    static var poses: URL { root.appendingPathComponent("Performance", isDirectory: true) }
    static var exports: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    static var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    static var work: URL { root.appendingPathComponent("Work", isDirectory: true) }
    static var books: URL { root.appendingPathComponent("Books", isDirectory: true) }

    static var all: [URL] { [data, media, thumbs, audio, references, poses, exports, models, work, books] }

    static func prepare() {
        let fm = FileManager.default
        for dir in all {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        var modelsURL = models
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? modelsURL.setResourceValues(values)
        var workURL = work
        try? workURL.setResourceValues(values)
    }

    static func media(_ name: String?) -> URL? { name.map { media.appendingPathComponent($0) } }
    static func thumb(_ name: String?) -> URL? { name.map { thumbs.appendingPathComponent($0) } }
    static func reference(_ name: String?) -> URL? { name.map { references.appendingPathComponent($0) } }
    static func audioFile(_ name: String?) -> URL? { name.map { audio.appendingPathComponent($0) } }

    static func directorySize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            total += Int64(v?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}

/// Small helper so escaping callbacks resume a continuation exactly once.
final class OnceFlag {
    private let lock = NSLock()
    private var fired = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    // Four separate files: main network data + three independent identity databases.
    @Published var db = MainDatabase() { didSet { save(db, "network.json") } }
    @Published var genealogy: [GenealogyPerson] = [] { didSet { save(genealogy, "genealogy.json") } }
    @Published var actors: [DigitalActor] = [] { didSet { save(actors, "actors.json") } }
    @Published var characters: [FictionalCharacter] = [] { didSet { save(characters, "characters.json") } }
    // v0.1.1: series cast memory and the book library live in their own files.
    @Published var castMemory: [CastMemoryEntry] = [] { didSet { save(castMemory, "castmemory.json") } }
    @Published var library = BookLibrary() { didSet { save(library, "books.json") } }

    @Published var unlocked = false
    private var loading = true

    private init() {
        AppPaths.prepare()
        db = load("network.json") ?? MainDatabase()
        genealogy = load("genealogy.json") ?? []
        actors = load("actors.json") ?? []
        characters = load("characters.json") ?? []
        castMemory = load("castmemory.json") ?? []
        library = load("books.json") ?? BookLibrary()
        loading = false
        Seed.applyIfNeeded(self)
        // Jobs that were running when the app was terminated go back to the queue (checkpoint recovery).
        for i in db.jobs.indices where db.jobs[i].state == .running {
            db.jobs[i].state = .queued
            db.jobs[i].message = "Recovered after app was suspended or terminated."
        }
    }

    // MARK: persistence

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard !loading else { return }
        let url = AppPaths.data.appendingPathComponent(name)
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            print("Save failed for \(name): \(error)")
        }
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        let url = AppPaths.data.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: lookups

    func video(_ id: UUID?) -> VideoItem? { guard let id else { return nil }; return db.videos.first { $0.id == id } }
    func channel(_ id: UUID?) -> Channel? { guard let id else { return nil }; return db.channels.first { $0.id == id } }
    func actor(_ id: UUID?) -> DigitalActor? { guard let id else { return nil }; return actors.first { $0.id == id } }
    func character(_ id: UUID?) -> FictionalCharacter? { guard let id else { return nil }; return characters.first { $0.id == id } }
    func location(_ id: UUID?) -> LocationEntry? { guard let id else { return nil }; return db.locations.first { $0.id == id } }
    func person(_ id: String?) -> GenealogyPerson? { guard let id else { return nil }; return genealogy.first { $0.id == id } }
    func production(_ id: UUID?) -> Production? { guard let id else { return nil }; return db.productions.first { $0.id == id } }
    func manifest(for videoID: UUID) -> SceneManifest? { db.manifests.last { $0.videoID == videoID } }

    var ownerChannel: Channel? { db.channels.first { $0.isOwnerChannel } }

    var releasedVideos: [VideoItem] {
        db.videos.filter { $0.isReleased }.sorted { ($0.releaseDate ?? $0.createdAt) > ($1.releaseDate ?? $1.createdAt) }
    }

    func update(_ v: VideoItem) { if let i = db.videos.firstIndex(where: { $0.id == v.id }) { db.videos[i] = v } }
    func update(_ c: Channel) { if let i = db.channels.firstIndex(where: { $0.id == c.id }) { db.channels[i] = c } }
    func update(_ a: DigitalActor) { if let i = actors.firstIndex(where: { $0.id == a.id }) { actors[i] = a } }
    func update(_ c: FictionalCharacter) { if let i = characters.firstIndex(where: { $0.id == c.id }) { characters[i] = c } }
    func update(_ l: LocationEntry) { if let i = db.locations.firstIndex(where: { $0.id == l.id }) { db.locations[i] = l } }
    func update(_ p: Production) { if let i = db.productions.firstIndex(where: { $0.id == p.id }) { db.productions[i] = p } }
    func update(_ m: ModelEntry) { if let i = db.models.firstIndex(where: { $0.id == m.id }) { db.models[i] = m } }
    func update(_ j: ProductionJob) { if let i = db.jobs.firstIndex(where: { $0.id == j.id }) { db.jobs[i] = j } }

    // MARK: viewing activity

    func recordWatch(_ id: UUID, position: Double) {
        db.history.removeAll { $0.videoID == id }
        db.history.insert(WatchRecord(videoID: id, position: position, date: Date()), at: 0)
        if db.history.count > 300 { db.history.removeLast(db.history.count - 300) }
    }

    func countPlay(_ id: UUID) {
        if let i = db.videos.firstIndex(where: { $0.id == id }) { db.videos[i].localPlays += 1 }
    }

    func toggleSubscription(_ id: UUID) {
        if db.subscriptions.contains(id) { db.subscriptions.removeAll { $0 == id } } else { db.subscriptions.append(id) }
    }

    func toggleWatchLater(_ id: UUID) {
        if db.watchLater.contains(id) { db.watchLater.removeAll { $0 == id } } else { db.watchLater.append(id) }
    }

    func notify(_ title: String, _ body: String) {
        db.notifications.insert(AppNotification(title: title, body: body), at: 0)
        if db.notifications.count > 200 { db.notifications.removeLast() }
        if db.settings.notificationsEnabled { LocalNotifier.post(title: title, body: body) }
    }

    func logNetwork(_ url: String, purpose: String, bytes: Int64, ok: Bool) {
        db.networkLog.insert(NetworkLogEntry(url: url, purpose: purpose, bytes: bytes, succeeded: ok), at: 0)
    }

    // MARK: deletion

    func deleteVideo(_ v: VideoItem) {
        if let u = AppPaths.media(v.fileName) { try? FileManager.default.removeItem(at: u) }
        if let u = AppPaths.thumb(v.thumbnailFileName) { try? FileManager.default.removeItem(at: u) }
        db.videos.removeAll { $0.id == v.id }
        db.watchLater.removeAll { $0 == v.id }
        db.history.removeAll { $0.videoID == v.id }
        db.comments.removeAll { $0.videoID == v.id }
        for i in db.playlists.indices { db.playlists[i].videoIDs.removeAll { $0 == v.id } }
    }

    func deleteActor(_ a: DigitalActor) {
        for r in a.references { if let u = AppPaths.reference(r.fileName) { try? FileManager.default.removeItem(at: u) } }
        for s in a.voice.samples { if let u = AppPaths.audioFile(s.fileName) { try? FileManager.default.removeItem(at: u) } }
        for p in a.performance.references {
            try? FileManager.default.removeItem(at: AppPaths.references.appendingPathComponent(p.videoFileName))
            if let pf = p.poseFileName { try? FileManager.default.removeItem(at: AppPaths.poses.appendingPathComponent(pf)) }
        }
        actors.removeAll { $0.id == a.id }
        for i in characters.indices where characters[i].actorID == a.id { characters[i].actorID = nil; characters[i].actorLocked = false }
        for p in db.productions.indices {
            for s in db.productions[p].castSlots.indices where db.productions[p].castSlots[s].actorID == a.id {
                db.productions[p].castSlots[s].actorID = nil
                db.productions[p].castSlots[s].locked = false
            }
        }
    }

    func deleteVoice(of actorID: UUID) {
        guard var a = actor(actorID) else { return }
        for s in a.voice.samples { if let u = AppPaths.audioFile(s.fileName) { try? FileManager.default.removeItem(at: u) } }
        a.voice = VoiceDNA()
        update(a)
    }

    func deleteCharacter(_ c: FictionalCharacter) {
        characters.removeAll { $0.id == c.id }
        for i in characters.indices { characters[i].relationships.removeAll { $0.otherCharacterID == c.id } }
        for p in db.productions.indices {
            for s in db.productions[p].castSlots.indices where db.productions[p].castSlots[s].characterID == c.id {
                db.productions[p].castSlots[s].characterID = nil
            }
        }
    }

    func deleteAllData() {
        let fm = FileManager.default
        for dir in AppPaths.all { try? fm.removeItem(at: dir) }
        AppPaths.prepare()
        loading = true
        db = MainDatabase()
        genealogy = []
        actors = []
        characters = []
        castMemory = []
        library = BookLibrary()
        loading = false
        save(castMemory, "castmemory.json"); save(library, "books.json")
        save(db, "network.json"); save(genealogy, "genealogy.json"); save(actors, "actors.json"); save(characters, "characters.json")
        Seed.applyIfNeeded(self)
    }

    /// Writes a portable backup (JSON databases only; media stays on device) into Exports.
    func exportBackup() throws -> URL {
        struct Backup: Encodable {
            let network: MainDatabase
            let genealogy: [GenealogyPerson]
            let actors: [DigitalActor]
            let characters: [FictionalCharacter]
            let exportedAt: Date
        }
        let b = Backup(network: db, genealogy: genealogy, actors: actors, characters: characters, exportedAt: Date())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let url = AppPaths.exports.appendingPathComponent("ZMFTube-backup-\(Int(Date().timeIntervalSince1970)).json")
        try enc.encode(b).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

// MARK: - Color helper

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255, g = Double((v >> 8) & 0xFF) / 255, b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

extension Double {
    var timecode: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let t = Int(self.rounded())
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension Int64 {
    var byteString: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
