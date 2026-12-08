// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Director department, rule-based: splits each scene into cinematic shots using standard
// coverage grammar (establishing → wide → singles/OTS on dialogue exchanges → inserts),
// then the Continuity engine annotates every shot. J.A.R.V.I.S. may later revise individual
// shots with the language model; this planner guarantees a complete, valid shot list offline.

import Foundation

public enum ShotPlanner {
    public static func plan(production p: Production, actors: [ActorProfile]) -> [Shot] {
        let doc = p.screenplay.document
        var shots: [Shot] = []
        let lockedByCode = Dictionary(p.shots.filter(\.locked).map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        for scene in doc.scenes {
            var sceneShots = planScene(scene, production: p, actors: actors)
            for i in sceneShots.indices {
                // Preserve approved/locked shots exactly (never destroy approved work).
                if let kept = lockedByCode[sceneShots[i].code] { sceneShots[i] = kept }
                else if let old = p.shots.first(where: { $0.code == sceneShots[i].code }) {
                    sceneShots[i].id = old.id
                    sceneShots[i].versions = old.versions
                    sceneShots[i].pinnedVersionID = old.pinnedVersionID
                    sceneShots[i].sourceFootageFile = old.sourceFootageFile
                    sceneShots[i].backend = old.backend
                    sceneShots[i].method = old.method
                }
            }
            shots += sceneShots
        }
        ContinuityEngine.annotate(&shots, production: p, actors: actors)
        return shots
    }

    static func lighting(for h: SceneHeading, style: String) -> String {
        let tod = h.timeOfDay
        if tod.contains("NIGHT") { return h.exterior ? "moonlit night exterior, sodium street lights, deep shadows" : "low-key night interior, practical lamps, warm pools of light" }
        if tod.contains("DAWN") || tod.contains("SUNRISE") { return "soft dawn light, cool blue to warm gold gradient" }
        if tod.contains("DUSK") || tod.contains("SUNSET") || tod.contains("EVENING") { return "golden hour backlight, long shadows" }
        return h.exterior ? "natural daylight, soft overcast fill" : "motivated window light, soft bounce fill"
    }

    public static func planScene(_ scene: Scene, production p: Production, actors: [ActorProfile]) -> [Shot] {
        let h = scene.heading
        let light = lighting(for: h, style: p.visualStyle)
        let speakers = scene.speakingCharacters
        let dialogue = scene.dialogue
        let props = BreakdownExtractor.props(ScreenplayDocument(elements: [], scenes: [scene]))
        var shots: [Shot] = []
        func costume(_ cast: [String]) -> String {
            cast.compactMap { name -> String? in
                guard let a = CastingDirector.actor(for: name, in: p, actors: actors) else { return nil }
                let w = p.character(named: name)?.wardrobe ?? ""
                return "\(name): " + (w.isEmpty ? (a.appearance.clothing.isEmpty ? a.hairAndWardrobe : a.appearance.clothing) : w)
            }.joined(separator: "; ")
        }
        func prompt(_ size: ShotSize, _ cast: [String], _ what: String) -> String {
            var parts = ["\(size.rawValue.lowercased()) of \(h.interior && !h.exterior ? "interior" : "exterior") \(h.location.lowercased())", what]
            for name in cast {
                if let a = CastingDirector.actor(for: name, in: p, actors: actors), !a.identityPrompt.isEmpty { parts.append("\(name.capitalized): \(a.identityPrompt)") }
                else { parts.append(name.capitalized) }
            }
            parts += [light, p.visualStyle, "film still, 35mm, highly detailed"]
            return parts.filter { !$0.isEmpty }.joined(separator: ", ")
        }
        func add(_ size: ShotSize, _ move: CameraMove, cast: [String], lines: [DialogueLine], action: String, perf: String) {
            let words = lines.reduce(0) { $0 + $1.text.split(separator: " ").count }
            let duration = max(2.5, min(12, Double(words) / 2.5 + (lines.isEmpty ? Double(action.split(separator: " ").count) / 4 + 2 : 1)))
            let code = String(format: "S%02d-%02d", scene.number, shots.count + 1)
            shots.append(Shot(code: code, sceneNumber: scene.number, index: shots.count, duration: duration, cast: cast, dialogue: lines,
                              performance: perf, size: size, move: move, location: h.location, interior: h.interior && !h.exterior,
                              timeOfDay: h.timeOfDay, lighting: light, costumes: costume(cast), props: props,
                              action: action, generationPrompt: prompt(size, cast, action.isEmpty ? (lines.first.map { "\($0.character.capitalized) speaking" } ?? "") : String(action.prefix(160)))))
        }
        let firstAction = scene.elements.first { $0.kind == .action }?.text ?? ""
        add(.establishing, h.exterior ? .crane : .pushIn, cast: [], lines: [], action: "Establish \(h.location.lowercased()), \(h.timeOfDay.lowercased())", perf: "")
        if !firstAction.isEmpty || speakers.isEmpty {
            add(.wide, .tracking, cast: speakers, lines: [], action: firstAction, perf: "Blocking per action description")
        }
        // Dialogue coverage: alternate singles and over-the-shoulders; group short consecutive lines.
        var i = 0
        var turn = 0
        while i < dialogue.count {
            var group = [dialogue[i]]
            while i + group.count < dialogue.count, dialogue[i + group.count].character == dialogue[i].character { group.append(dialogue[i + group.count]) }
            let speaker = dialogue[i].character
            let listener = speakers.first { $0 != speaker }
            let emotional = group.contains { ($0.parenthetical ?? "").range(of: "whisper|cry|tear|soft|break|shout|scream|angry", options: [.regularExpression, .caseInsensitive]) != nil }
            let size: ShotSize = emotional ? .closeUp : (turn % 3 == 2 && listener != nil ? .overShoulder : .medium)
            let move: CameraMove = emotional ? .pushIn : (turn % 4 == 3 ? .handheld : .locked)
            let cast = size == .overShoulder ? [speaker] + (listener.map { [$0] } ?? []) : [speaker]
            let perf = group.compactMap(\.parenthetical).joined(separator: " ")
            add(size, move, cast: cast, lines: group, action: "", perf: perf.isEmpty ? "Naturalistic delivery" : perf)
            i += group.count; turn += 1
        }
        if let lastAction = scene.elements.last(where: { $0.kind == .action })?.text, lastAction != firstAction {
            add(props.isEmpty ? .wide : .extremeCloseUp, .pullOut, cast: speakers, lines: [], action: lastAction, perf: "Scene button")
        }
        return shots
    }
}

public enum ContinuityEngine {
    /// Annotate shots with continuity state and warnings (spec §15).
    public static func annotate(_ shots: inout [Shot], production p: Production, actors: [ActorProfile]) {
        var lastWardrobe: [String: String] = [:]
        var lastLocation: String?
        var lastScene = -1
        var injuries: [String: String] = [:]
        let injuryWords = "bleed|blood|wound|bruise|cut on|bandage|limp|scar|broken arm|sling|cast on"
        for i in shots.indices {
            var notes: [String] = []
            let s = shots[i]
            if s.sceneNumber != lastScene {
                if let l = lastLocation, l == s.location { notes.append("Same location as previous scene — match set dressing and lighting.") }
                lastScene = s.sceneNumber
            }
            for name in s.cast {
                // Locked casting must resolve to the same actor in every shot.
                if let role = p.character(named: name), let a = p.assignment(for: role.id) {
                    if !actors.contains(where: { $0.id == a.actorID }) { notes.append("⚠︎ \(name): assigned actor profile is missing.") }
                    else if let actor = actors.first(where: { $0.id == a.actorID }), !actor.consent.allowsAppearance {
                        notes.append("⚠︎ \(name): actor consent for appearance is not active — rendering paused for this role.")
                    }
                } else {
                    notes.append("⚠︎ \(name) is uncast.")
                }
                let wardrobe = s.costumes.components(separatedBy: "; ").first { $0.hasPrefix(name + ":") } ?? ""
                if let prev = lastWardrobe[name], !wardrobe.isEmpty, prev != wardrobe, s.sceneNumber == shots[max(0, i - 1)].sceneNumber {
                    notes.append("⚠︎ \(name): wardrobe changes mid-scene (\(prev) → \(wardrobe)).")
                }
                if !wardrobe.isEmpty { lastWardrobe[name] = wardrobe }
                if let inj = injuries[name] { notes.append("\(name) carries injury from earlier: \(inj).") }
            }
            if let r = s.action.range(of: injuryWords, options: [.regularExpression, .caseInsensitive]) {
                for name in s.cast where s.action.uppercased().contains(name) { injuries[name] = String(s.action[r]) }
            }
            if i > 0, shots[i - 1].sceneNumber == s.sceneNumber {
                let prev = shots[i - 1]
                if prev.size == s.size && prev.cast == s.cast && prev.move == s.move { notes.append("Consecutive identical framing — consider a different angle to avoid a jump cut.") }
                if prev.cast.count == 2 && s.cast.count == 2 { notes.append("Keep 180° line: \(s.cast[0]) screen-left, \(s.cast[1]) screen-right.") }
                notes.append("Use \(prev.code) pinned frame as continuity reference.")
            }
            lastLocation = s.location
            shots[i].continuityNotes = notes
        }
    }

    public static func warnings(_ shots: [Shot]) -> [(code: String, note: String)] {
        shots.flatMap { s in s.continuityNotes.filter { $0.hasPrefix("⚠︎") }.map { (s.code, $0) } }
    }
}
