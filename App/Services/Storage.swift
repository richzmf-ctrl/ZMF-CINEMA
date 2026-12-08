// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Production database: Codable JSON documents in the app sandbox with complete-until-first-
// unlock data protection (spec §27). Layout:
//   Application Support/ZMF/productions/<id>/production.json + media/…
//   Application Support/ZMF/actors/<id>/actor.json + references, voice samples
//   Application Support/ZMF/universes.json, jobs.json, jarvis.json
//   Application Support/ZMF/models/…  (excluded from iCloud backup)

import Foundation
import SwiftUI
import ZMFCore

enum AppPaths {
    static let root: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ZMF", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return u
    }()
    static func dir(_ name: String) -> URL {
        let u = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var productions: URL { dir("productions") }
    static var actors: URL { dir("actors") }
    static var models: URL { dir("models") }
    static var exports: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Final Cuts", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var temp: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("zmf", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func production(_ id: UUID) -> URL { let u = productions.appendingPathComponent(id.uuidString, isDirectory: true); try? FileManager.default.createDirectory(at: u.appendingPathComponent("media"), withIntermediateDirectories: true); return u }
    static func media(_ id: UUID) -> URL { production(id).appendingPathComponent("media", isDirectory: true) }
    static func actor(_ id: UUID) -> URL { let u = actors.appendingPathComponent(id.uuidString, isDirectory: true); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    static func excludeFromBackup(_ url: URL) {
        var u = url; var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
    }
    static func size(of url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

let jsonEncoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }()
let jsonDecoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

struct JarvisMessage: Codable, Identifiable, Hashable { var id = UUID(); var role: String; var department: String; var text: String; var date = Date(); var productionID: UUID? }
struct JarvisMemory: Codable { var messages: [JarvisMessage] = []; var projectNotes: [UUID: [String]] = [:] }
struct PlaybackState: Codable { var position: Double; var updatedAt: Date }

@MainActor
final class StudioStore: ObservableObject {
    @Published var productions: [Production] = []
    @Published var actors: [ActorProfile] = []
    @Published var universes: [Universe] = []
    @Published var jarvis = JarvisMemory()
    @Published var playback: [UUID: PlaybackState] = [:]
    @Published var favorites: Set<UUID> = []
    @Published var lastError: String?

    init() { loadAll() }

    func loadAll() {
        let fm = FileManager.default
        productions = ((try? fm.contentsOfDirectory(at: AppPaths.productions, includingPropertiesForKeys: nil)) ?? []).compactMap {
            guard let d = try? Data(contentsOf: $0.appendingPathComponent("production.json")) else { return nil }
            return try? jsonDecoder.decode(Production.self, from: d)
        }.sorted { $0.updatedAt > $1.updatedAt }
        actors = ((try? fm.contentsOfDirectory(at: AppPaths.actors, includingPropertiesForKeys: nil)) ?? []).compactMap {
            guard let d = try? Data(contentsOf: $0.appendingPathComponent("actor.json")) else { return nil }
            return try? jsonDecoder.decode(ActorProfile.self, from: d)
        }.sorted { $0.createdAt < $1.createdAt }
        universes = load("universes.json") ?? [Universe(name: "ZMF Cinematic Universe")]
        jarvis = load("jarvis.json") ?? JarvisMemory()
        playback = load("playback.json") ?? [:]
        favorites = load("favorites.json") ?? []
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let d = try? Data(contentsOf: AppPaths.root.appendingPathComponent(name)) else { return nil }
        return try? jsonDecoder.decode(T.self, from: d)
    }
    private func persist<T: Encodable>(_ v: T, _ name: String) {
        do { try AppPaths.write(try jsonEncoder.encode(v), to: AppPaths.root.appendingPathComponent(name)) } catch { lastError = error.localizedDescription }
    }

    func production(_ id: UUID) -> Production? { productions.first { $0.id == id } }

    func save(_ p: Production) {
        var p = p
        p.updatedAt = Date()
        if let i = productions.firstIndex(where: { $0.id == p.id }) { productions[i] = p } else { productions.insert(p, at: 0) }
        do { try AppPaths.write(try jsonEncoder.encode(p), to: AppPaths.production(p.id).appendingPathComponent("production.json")) }
        catch { lastError = error.localizedDescription }
    }

    func update(_ id: UUID, _ f: (inout Production) -> Void) {
        guard var p = production(id) else { return }
        f(&p); save(p)
    }

    func delete(_ p: Production) {
        try? FileManager.default.removeItem(at: AppPaths.production(p.id))
        productions.removeAll { $0.id == p.id }
    }

    func save(_ a: ActorProfile) {
        if let i = actors.firstIndex(where: { $0.id == a.id }) { actors[i] = a } else { actors.append(a) }
        do { try AppPaths.write(try jsonEncoder.encode(a), to: AppPaths.actor(a.id).appendingPathComponent("actor.json")) }
        catch { lastError = error.localizedDescription }
    }

    /// Deleting an actor removes every reference photo and voice sample on disk (spec §11).
    func delete(_ a: ActorProfile) {
        try? FileManager.default.removeItem(at: AppPaths.actor(a.id))
        actors.removeAll { $0.id == a.id }
        for var p in productions where p.casting.contains(where: { $0.actorID == a.id }) {
            p.casting.removeAll { $0.actorID == a.id }; save(p)
        }
    }

    func saveUniverses() { persist(universes, "universes.json") }
    func saveJarvis() { persist(jarvis, "jarvis.json") }
    func savePlayback() { persist(playback, "playback.json") }
    func saveFavorites() { persist(favorites, "favorites.json") }

    func url(_ p: Production, _ relative: String?) -> URL? {
        guard let r = relative else { return nil }
        return AppPaths.production(p.id).appendingPathComponent(r)
    }
    func actorURL(_ a: ActorProfile, _ file: String?) -> URL? { file.map { AppPaths.actor(a.id).appendingPathComponent($0) } }

    /// Full backup archive of the studio database (no model weights) into Files.
    func exportBackup() throws -> URL {
        let out = AppPaths.exports.appendingPathComponent("ZMF-Studio-Backup-\(Int(Date().timeIntervalSince1970)).zmfbackup", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for name in ["productions", "actors"] {
            try FileManager.default.copyItem(at: AppPaths.root.appendingPathComponent(name), to: out.appendingPathComponent(name))
        }
        for f in ["universes.json", "jarvis.json"] {
            let src = AppPaths.root.appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: src.path) { try FileManager.default.copyItem(at: src, to: out.appendingPathComponent(f)) }
        }
        return out
    }

    func restoreBackup(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        for name in ["productions", "actors"] {
            let src = url.appendingPathComponent(name)
            guard let items = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else { continue }
            for item in items {
                let dest = AppPaths.root.appendingPathComponent(name).appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: item, to: dest) }
            }
        }
        loadAll()
    }

    func deleteAllPersonalData() {
        for name in ["productions", "actors"] { try? FileManager.default.removeItem(at: AppPaths.root.appendingPathComponent(name)) }
        for f in ["universes.json", "jarvis.json", "playback.json", "favorites.json", "jobs.json"] { try? FileManager.default.removeItem(at: AppPaths.root.appendingPathComponent(f)) }
        loadAll()
    }
}
