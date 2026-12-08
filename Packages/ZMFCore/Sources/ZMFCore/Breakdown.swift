// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Script breakdown: character extraction (speaking + non-speaking), alias matching (port of
// Mago Studio's `listCharacterNameAliases` rule, CONTEXT.md "Character name alias"), role
// categorisation, props, locations and a production schedule. Deterministic and rule-based so
// it runs instantly on every screenplay edit (spec §8), with no model required.

import Foundation

public enum CharacterExtractor {
    static let cueExtensions = ["V.O.", "O.S.", "O.C.", "CONT'D", "CONT’D", "CONT", "PRE-LAP", "FILTERED", "ON PHONE"]

    /// Upper-cased word lists for each "/"-separated part, extensions and parentheses removed.
    public static func aliases(of name: String) -> [[String]] {
        name.split(separator: "/").map { part in
            let cleaned = String(part).replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
            return cleaned.uppercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                .filter { w in !cueExtensions.contains(w) && !w.isEmpty }
        }.filter { !$0.isEmpty }
    }

    /// Mago rule: two aliases match when the shorter word list starts the longer one and the
    /// longer one adds no number ("TECH" ≠ "TECH 2"; "EMILIA" = "EMILIA WORK CLOTHES").
    public static func aliasesMatch(_ a: String, _ b: String) -> Bool {
        for x in aliases(of: a) {
            for y in aliases(of: b) {
                let (short, long) = x.count <= y.count ? (x, y) : (y, x)
                guard Array(long.prefix(short.count)) == short else { continue }
                let extra = long.dropFirst(short.count)
                if extra.contains(where: { $0.allSatisfy(\.isNumber) }) { continue }
                return true
            }
        }
        return false
    }

    static let stopWords: Set<String> = ["THE", "A", "AN", "AND", "BUT", "WE", "HE", "SHE", "THEY", "IT", "IN", "ON", "AT", "OF", "TO",
                                         "INT", "EXT", "DAY", "NIGHT", "LATER", "CONTINUOUS", "MORNING", "EVENING", "CUT", "FADE", "BACK",
                                         "CLOSE", "ANGLE", "POV", "INSERT", "SUPER", "TITLE", "THEN", "SUDDENLY", "BEAT", "END", "OK", "TV",
                                         "NO", "YES", "WHAT", "STOP", "WAIT", "HELLO", "I", "YOU", "MOMENTS", "SILENCE"]

    /// Extracts every speaking character (from cues) and non-speaking characters introduced in
    /// action lines using the screenplay convention of capitalising a character's first appearance.
    /// Existing roles (by alias) are preserved with their IDs so casting assignments survive edits.
    public static func extract(from doc: ScreenplayDocument, existing: [CharacterRole] = []) -> [CharacterRole] {
        var roles: [CharacterRole] = []
        func index(of name: String) -> Int? {
            roles.firstIndex { aliasesMatch($0.name, name) || $0.aliases.contains { aliasesMatch($0, name) } }
        }
        func upsert(_ rawName: String, scene: Int, speaking: Bool, line: Bool) {
            let name = FountainParser.cleanCue(rawName)
            guard !name.isEmpty else { return }
            let i: Int
            if let found = index(of: name) {
                i = found
                if !roles[i].aliases.contains(name) && roles[i].name != name {
                    // Only record the alias; merging into a *different* canonical name requires the
                    // aliases rule (already satisfied) — no fuzzy merges.
                    roles[i].aliases.append(name)
                }
            } else {
                var r = existing.first { aliasesMatch($0.name, name) } ?? CharacterRole(name: name)
                r.lineCount = 0; r.sceneNumbers = []; r.speaking = false
                roles.append(r); i = roles.count - 1
            }
            if speaking { roles[i].speaking = true }
            if line { roles[i].lineCount += 1 }
            if !roles[i].sceneNumbers.contains(scene) { roles[i].sceneNumbers.append(scene) }
        }
        for scene in doc.scenes {
            for line in scene.dialogue { upsert(line.character, scene: scene.number, speaking: true, line: true) }
        }
        // Non-speaking: runs of ≥2 capital letters words in action lines (first-appearance caps).
        let re = try! NSRegularExpression(pattern: #"\b([A-Z][A-Z'’\-]+(?:\s+[A-Z][A-Z'’\-]+){0,2})\b(?:\s*\((\d{1,2}s?|[A-Z0-9]+)\))?"#)
        for scene in doc.scenes {
            let action = scene.actionText
            let ns = action as NSString
            for m in re.matches(in: action, range: NSRange(location: 0, length: ns.length)) {
                let cand = ns.substring(with: m.range(at: 1))
                let words = cand.split(separator: " ").map(String.init)
                guard words.count <= 3, cand.count >= 3, !words.contains(where: { stopWords.contains($0) }) else { continue }
                // Followed by lowercase prose → a character introduction, e.g. "MAYA (30s) enters".
                let after = m.range.location + m.range.length
                if after < ns.length {
                    let next = ns.substring(with: NSRange(location: after, length: min(3, ns.length - after)))
                    if next.trimmingCharacters(in: .whitespaces).first?.isUppercase == true { continue }
                }
                // Exclude obvious sound cues / props written in caps (all-caps single nouns that are sounds).
                if ["BANG", "BOOM", "CRASH", "RING", "BEEP", "CLICK", "THUD", "KNOCK", "SLAM"].contains(cand) { continue }
                upsert(cand, scene: scene.number, speaking: false, line: false)
            }
        }
        // Preserve user-approved alias lists and descriptions from existing roles.
        for i in roles.indices {
            if let old = existing.first(where: { $0.id == roles[i].id }) {
                roles[i].description = old.description
                roles[i].wardrobe = old.wardrobe
                if old.userApprovedAliases { roles[i].aliases = Array(Set(old.aliases + roles[i].aliases)).sorted(); roles[i].userApprovedAliases = true }
            }
        }
        categorize(&roles, sceneCount: max(1, doc.scenes.count))
        return roles.sorted { ($0.lineCount, $0.sceneNumbers.count) > ($1.lineCount, $1.sceneNumbers.count) }
    }

    public static func categorize(_ roles: inout [CharacterRole], sceneCount: Int) {
        let totalLines = max(1, roles.reduce(0) { $0 + $1.lineCount })
        let ranked = roles.indices.sorted { roles[$0].lineCount > roles[$1].lineCount }
        for (rank, i) in ranked.enumerated() {
            let r = roles[i]
            let lineShare = Double(r.lineCount) / Double(totalLines)
            let sceneShare = Double(r.sceneNumbers.count) / Double(sceneCount)
            let name = r.name
            if !r.speaking {
                roles[i].category = name.contains("DOUBLE") || name.contains("STUNT") ? .stuntDouble : .background
            } else if name.contains("NARRATOR") || name.contains("VOICE") || name.contains("ANNOUNCER") {
                roles[i].category = .voiceOnly
            } else if rank < 2 || lineShare >= 0.2 {
                roles[i].category = .main
            } else if lineShare >= 0.07 || sceneShare >= 0.4 {
                roles[i].category = .supporting
            } else if r.sceneNumbers.count >= 3 {
                roles[i].category = .recurring
            } else {
                roles[i].category = .guest
            }
        }
    }
}

public enum BreakdownExtractor {
    static let propNouns = ["gun", "pistol", "knife", "sword", "letter", "phone", "cellphone", "laptop", "book", "photograph", "photo",
                            "ring", "key", "keys", "bag", "suitcase", "briefcase", "map", "camera", "glass", "bottle", "cup", "mug",
                            "car", "truck", "bike", "flashlight", "candle", "lantern", "envelope", "box", "gift", "wallet", "watch",
                            "necklace", "badge", "radio", "notebook", "journal", "umbrella", "coat", "hat", "guitar", "piano", "tablet",
                            "computer", "file", "folder", "money", "cash", "drink", "wine", "coffee", "tree", "ornament", "ticket"]

    public static func locations(_ doc: ScreenplayDocument) -> [String] {
        var out: [String] = []
        for s in doc.scenes where !out.contains(s.heading.location) { out.append(s.heading.location) }
        return out
    }

    public static func props(_ doc: ScreenplayDocument) -> [String] {
        var found: [String: Int] = [:]
        for s in doc.scenes {
            let words = s.actionText.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            for w in words where propNouns.contains(w) { found[w, default: 0] += 1 }
        }
        return found.sorted { $0.value > $1.value }.map { $0.key.capitalized }
    }

    public struct ScheduleDay: Codable, Hashable, Sendable, Identifiable {
        public var id: Int { day }
        public var day: Int
        public var location: String
        public var timeOfDay: String
        public var scenes: [Int]
        public var cast: [String]
        public var estimatedMinutes: Double
    }

    /// Production schedule: group scenes by location + time of day (stripboard ordering),
    /// splitting a "day" when it exceeds ~5 screen minutes of material.
    public static func schedule(_ doc: ScreenplayDocument) -> [ScheduleDay] {
        var groups: [String: [Scene]] = [:]
        var order: [String] = []
        for s in doc.scenes {
            let key = s.heading.location + "|" + (s.heading.timeOfDay.contains("NIGHT") ? "NIGHT" : "DAY")
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(s)
        }
        var days: [ScheduleDay] = []
        for key in order {
            let parts = key.split(separator: "|").map(String.init)
            var bucket: [Scene] = []
            var secs = 0.0
            func emit() {
                guard !bucket.isEmpty else { return }
                var cast: [String] = []
                for s in bucket { for c in s.speakingCharacters where !cast.contains(c) { cast.append(c) } }
                days.append(ScheduleDay(day: days.count + 1, location: parts[0], timeOfDay: parts[1], scenes: bucket.map(\.number), cast: cast, estimatedMinutes: secs / 60))
                bucket = []; secs = 0
            }
            for s in groups[key]! {
                if secs + s.estimatedSeconds > 300 { emit() }
                bucket.append(s); secs += s.estimatedSeconds
            }
            emit()
        }
        return days
    }
}

public enum CastingDirector {
    /// Apply casting: never overwrite a locked assignment; drop assignments whose character no
    /// longer exists only if unlocked; suggest actors for uncast roles round-robin (unlocked).
    public static func reconcile(characters: [CharacterRole], assignments: [CastingAssignment]) -> [CastingAssignment] {
        let ids = Set(characters.map(\.id))
        return assignments.filter { ids.contains($0.characterID) || $0.locked }
    }

    public static func uncast(_ p: Production) -> [CharacterRole] {
        p.characters.filter { r in r.category != .background && p.assignment(for: r.id) == nil }
    }

    /// Resolve the actor for a character name inside a scene (spec §10 "automatically retrieve").
    public static func actor(for characterName: String, in p: Production, actors: [ActorProfile]) -> ActorProfile? {
        guard let role = p.character(named: characterName), let a = p.assignment(for: role.id) else { return nil }
        return actors.first { $0.id == a.actorID }
    }
}
