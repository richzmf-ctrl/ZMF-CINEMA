import Foundation
import SwiftUI

// Isolated House — an original reality-competition format simulated on the phone.
// Houseguests are fictional. Every competition, nomination and vote is decided when it is played (weighted
// chance, relationships and, when available, the on-device language model) — nothing is decided in advance.
// The app writes what happened into a screenplay episode; it does not generate video of it.

enum VoiceCasting {
    /// A distinct Apple system voice setting for the n-th performer. Speech synthesis, not voice cloning.
    @MainActor
    static func voice(index: Int) -> VoiceDNA {
        let voices = VoiceEngine.englishVoices
        var v = VoiceDNA()
        v.kind = .systemVoice
        if !voices.isEmpty { v.voiceIdentifier = voices[index % voices.count].identifier }
        v.pitch = 0.82 + Float(index % 7) * 0.06
        v.rate = 0.46 + Float(index % 4) * 0.02
        return v
    }

    /// Gives every digital actor and SMP creator without a voice one of their own. Returns how many were set.
    @MainActor
    static func assignMissing() -> Int {
        var n = 0
        var actors = AppStore.shared.actors
        for i in actors.indices where actors[i].voice.kind == .none {
            actors[i].voice = voice(index: i)
            n += 1
        }
        if n > 0 { AppStore.shared.actors = actors }
        let smp = SMPStore.shared
        var changed = false
        for i in smp.state.creators.indices where smp.state.creators[i].voice == nil {
            smp.state.creators[i].voice = voice(index: i + 3)
            n += 1
            changed = true
        }
        if changed { smp.saveNow() }
        return n
    }
}

enum HousePhase: String, Codable {
    case moveIn = "Move-in day"
    case headOfHouse = "Head of House competition"
    case nominations = "Nominations"
    case safety = "Safety Pass competition"
    case eviction = "Eviction vote"
    case finale = "Finale"
    case finished = "Season complete"
}

struct Houseguest: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var bio: String
    var physical: Double
    var mental: Double
    var social: Double
    var voice = VoiceDNA()
    var evictedWeek: Int?
}

struct HouseEvent: Identifiable, Codable, Hashable {
    var id = UUID()
    var week: Int
    var phase: String
    var text: String
    var speaker: String?        // set for confession-room lines
    var audioFile: String?      // rendered voice line in the Audio folder
}

struct HouseSeason: Identifiable, Codable {
    static let micNote = "Wears a small lapel microphone clipped at the collar, wired to a mic pack clipped to the waistband at the back."

    var id = UUID()
    var title: String
    var guests: [Houseguest]
    var week = 1
    var phase: HousePhase = .moveIn
    var events: [HouseEvent] = []
    var relations: [String: [String: Int]] = [:]
    var hoh: String?
    var lastHoH: String?
    var nominees: [String] = []
    var winner: String?
    var productionID: UUID?
    var episodeWeeks: [Int] = []
    var created = Date()

    var active: [Houseguest] { guests.filter { $0.evictedWeek == nil } }

    @MainActor
    static var defaultGuests: [Houseguest] {
        let list: [(String, String, Double, Double, Double)] = [
            ("Tessa Varn", "Former college sprinter, blunt, hates being lied to.", 0.9, 0.5, 0.4),
            ("Dorian Pike", "Charming bartender who befriends everyone and commits to no one.", 0.5, 0.6, 0.95),
            ("Mina Okoro", "Chess coach. Quiet, counts votes in her head all day.", 0.3, 0.95, 0.5),
            ("Caleb Rusk", "Ranch hand, loyal to a fault, terrible at keeping secrets.", 0.85, 0.35, 0.6),
            ("Priya Lund", "Law student who argues for fun and remembers every promise.", 0.4, 0.85, 0.7),
            ("Jonah Feld", "Stand-up comic. Uses jokes to dodge every serious talk.", 0.5, 0.55, 0.85),
            ("Ruth Calder", "Retired nurse, the house parent, far more ruthless than she looks.", 0.3, 0.7, 0.9),
            ("Axel Brandt", "Gym owner who wants to win every competition and says so.", 0.95, 0.4, 0.3),
            ("Lena Moreau", "Wedding planner. Organised, persuasive, holds grudges politely.", 0.45, 0.75, 0.8),
            ("Sam Whitlow", "Shy game developer who notices everything and says little.", 0.35, 0.9, 0.35),
            ("Bianca Reyes", "Salon owner, loud, generous, starts and ends most arguments.", 0.55, 0.5, 0.75),
            ("Theo Nakamura", "Surf instructor, relaxed, underestimated, very competitive under pressure.", 0.8, 0.6, 0.65)
        ]
        return list.enumerated().map { i, g in
            Houseguest(name: g.0, bio: g.1, physical: g.2, mental: g.3, social: g.4, voice: VoiceCasting.voice(index: i))
        }
    }
}

@MainActor
final class HouseStore: ObservableObject {
    static let shared = HouseStore()
    private static var url: URL { AppPaths.data.appendingPathComponent("house.json") }

    @Published var seasons: [HouseSeason] = [] { didSet { save() } }
    @Published var busy = false
    @Published var notice: String?
    @Published var useLanguageModel = true
    @Published var renderVoices = true

    private init() {
        if let d = try? Data(contentsOf: HouseStore.url), let s = try? JSONDecoder().decode([HouseSeason].self, from: d) { seasons = s }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(seasons) { try? d.write(to: HouseStore.url, options: [.atomic]) }
    }

    func newSeason(title: String, guests: [Houseguest]) {
        var s = HouseSeason(title: title.isEmpty ? "Isolated House — Season \(seasons.count + 1)" : title, guests: guests)
        for a in guests {
            var row: [String: Int] = [:]
            for b in guests where b.name != a.name { row[b.name] = Int.random(in: -2...3) }
            s.relations[a.name] = row
        }
        seasons.insert(s, at: 0)
    }

    func delete(_ id: UUID) {
        guard let s = seasons.first(where: { $0.id == id }) else { return }
        for e in s.events { if let f = e.audioFile { try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f)) } }
        seasons.removeAll { $0.id == id }
    }

    // MARK: Simulation

    private func rel(_ s: HouseSeason, _ a: String, _ b: String) -> Int { s.relations[a]?[b] ?? 0 }
    private func bump(_ s: inout HouseSeason, _ a: String, _ b: String, _ d: Int) {
        guard a != b else { return }
        s.relations[a, default: [:]][b] = Swift.max(-10, Swift.min(10, (s.relations[a]?[b] ?? 0) + d))
    }

    /// Winner of a competition: the relevant skill matters, but chance matters more.
    private func compete(_ players: [Houseguest], week: Int) -> (Houseguest, String) {
        let kinds = ["endurance", "puzzle", "memory quiz", "obstacle course", "balance", "precision"]
        let kind = kinds[(week + players.count) % kinds.count]
        let physical = ["endurance", "obstacle course", "balance"].contains(kind)
        let scored = players.map { g in (g, (physical ? g.physical : g.mental) * 0.45 + Double.random(in: 0...1)) }
        return (scored.max { $0.1 < $1.1 }!.0, kind)
    }

    private func confess(_ g: Houseguest, _ s: HouseSeason, situation: String) async -> String? {
        guard useLanguageModel, Jarvis.isAvailable else { return nil }
        let feelings = (s.relations[g.name] ?? [:]).filter { n, _ in s.active.contains { $0.name == n } }
            .sorted { $0.value > $1.value }
        let likes = feelings.prefix(2).map { $0.key }.joined(separator: ", ")
        let dislikes = feelings.suffix(2).map { $0.key }.joined(separator: ", ")
        let instructions = """
        You are \(g.name), a fictional contestant on the reality competition show Isolated House. \(g.bio)
        You are alone in the Confession Room talking to camera, wearing your lapel microphone. Speak in first person, \
        in character, two or three sentences, no stage directions, no quotation marks.
        """
        let prompt = "Week \(s.week). \(situation) You currently trust: \(likes.isEmpty ? "nobody" : likes). You are wary of: \(dislikes.isEmpty ? "nobody" : dislikes). What do you say to camera?"
        guard let reply = try? await Jarvis.respond(instructions: instructions, prompt: prompt) else { return nil }
        let line = reply.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n"))
        return line.isEmpty ? nil : String(line.prefix(500))
    }

    private func addConfession(_ s: inout HouseSeason, _ name: String, situation: String) async {
        guard let g = s.guests.first(where: { $0.name == name }), let line = await confess(g, s, situation: situation) else { return }
        var e = HouseEvent(week: s.week, phase: "Confession Room", text: line, speaker: name)
        if renderVoices, let r = try? await SpeechFileRenderer.renderLine(line, voice: g.voice) { e.audioFile = r.0 }
        s.events.append(e)
    }

    private func log(_ s: inout HouseSeason, _ text: String) {
        s.events.append(HouseEvent(week: s.week, phase: s.phase.rawValue, text: text))
    }

    /// Plays the next phase of the season.
    func advance(_ id: UUID) async {
        guard !busy, let idx = seasons.firstIndex(where: { $0.id == id }) else { return }
        busy = true
        defer { busy = false }
        var s = seasons[idx]
        let active = s.active
        switch s.phase {
        case .moveIn:
            log(&s, "\(active.count) houseguests move into the Isolated House. Every one of them is fitted with a lapel microphone and a mic pack on the waistband, worn at all times. There is no contact with the outside world.")
            if let first = active.randomElement() { await addConfession(&s, first.name, situation: "You have just moved in and met everyone.") }
            s.phase = .headOfHouse

        case .headOfHouse:
            let eligible = active.count > 3 ? active.filter { $0.name != s.lastHoH } : active
            let (w, kind) = compete(eligible, week: s.week)
            s.hoh = w.name
            log(&s, "Week \(s.week): \(w.name) wins the \(kind) competition and becomes Head of House\(s.lastHoH.map { " (\($0), last week's Head of House, could not compete)" } ?? "").")
            await addConfession(&s, w.name, situation: "You just won Head of House and must nominate two people for eviction.")
            if active.count == 3 {
                s.nominees = active.filter { $0.name != w.name }.map { $0.name }
                log(&s, "With three houseguests left, \(w.name) alone will decide which of \(s.nominees.joined(separator: " and ")) reaches the finale.")
                s.phase = .eviction
            } else {
                s.phase = .nominations
            }

        case .nominations:
            guard let hoh = s.hoh else { s.phase = .headOfHouse; break }
            let others = active.filter { $0.name != hoh }
            let ranked = others.map { ($0.name, rel(s, hoh, $0.name) + Int.random(in: -2...2)) }.sorted { $0.1 < $1.1 }
            s.nominees = ranked.prefix(2).map { $0.0 }
            for n in s.nominees { bump(&s, n, hoh, -4); bump(&s, hoh, n, -1) }
            log(&s, "\(hoh) nominates \(s.nominees.joined(separator: " and ")) for eviction.")
            if let n = s.nominees.randomElement() { await addConfession(&s, n, situation: "\(hoh) has just nominated you for eviction.") }
            s.phase = .safety

        case .safety:
            guard let hoh = s.hoh else { s.phase = .headOfHouse; break }
            var names = [hoh] + s.nominees
            let fixed = names
            names += Array(active.map { $0.name }.filter { !fixed.contains($0) }.shuffled().prefix(3))
            let players = active.filter { names.contains($0.name) }
            let (w, kind) = compete(players, week: s.week + 3)
            log(&s, "\(players.map { $0.name }.joined(separator: ", ")) play the \(kind) Safety Pass competition. \(w.name) wins the Safety Pass.")
            var saved: String?
            if s.nominees.contains(w.name) {
                saved = w.name
            } else if w.name != hoh, let best = s.nominees.max(by: { rel(s, w.name, $0) < rel(s, w.name, $1) }), rel(s, w.name, best) >= 3 {
                saved = best
            }
            if let saved {
                let pool = active.map { $0.name }.filter { $0 != hoh && $0 != w.name && !s.nominees.contains($0) }
                let replacement = pool.min { rel(s, hoh, $0) + Int.random(in: -1...1) < rel(s, hoh, $1) + Int.random(in: -1...1) }
                s.nominees.removeAll { $0 == saved }
                bump(&s, saved, w.name, 4)
                if let r = replacement {
                    s.nominees.append(r)
                    bump(&s, r, hoh, -4)
                    log(&s, "\(w.name) uses the Safety Pass to save \(saved == w.name ? "themself" : saved). \(hoh) names \(r) as the replacement nominee.")
                } else {
                    log(&s, "\(w.name) uses the Safety Pass to save \(saved == w.name ? "themself" : saved). Nobody is left to replace them.")
                }
            } else {
                log(&s, "\(w.name) decides not to use the Safety Pass. The nominations stay the same.")
            }
            await addConfession(&s, w.name, situation: "You won the Safety Pass and \(saved == nil ? "chose not to use it" : "used it").")
            s.phase = .eviction

        case .eviction:
            guard let hoh = s.hoh, s.nominees.count >= 1 else { s.phase = .headOfHouse; break }
            var evicted = s.nominees[0]
            if s.nominees.count >= 2 {
                let a = s.nominees[0], b = s.nominees[1]
                let voters = active.map { $0.name }.filter { $0 != hoh && !s.nominees.contains($0) }
                var votesA: [String] = [], votesB: [String] = []
                for v in voters {
                    // Each voter evicts the nominee they like less; close calls can go either way.
                    if rel(s, v, a) + Int.random(in: -2...2) <= rel(s, v, b) + Int.random(in: -2...2) { votesA.append(v) } else { votesB.append(v) }
                }
                if votesA.count == votesB.count {
                    evicted = rel(s, hoh, a) <= rel(s, hoh, b) ? a : b
                    log(&s, voters.isEmpty ? "\(hoh) casts the only vote and evicts \(evicted)." : "The vote is tied \(votesA.count)–\(votesB.count). \(hoh) breaks the tie and evicts \(evicted).")
                } else {
                    evicted = votesA.count > votesB.count ? a : b
                    log(&s, "By a vote of \(Swift.max(votesA.count, votesB.count))–\(Swift.min(votesA.count, votesB.count)), \(evicted) is evicted from the Isolated House.")
                }
                for group in [votesA, votesB] { for x in group { for y in group { bump(&s, x, y, 1) } } }
                let against = evicted == a ? votesA : votesB
                for v in against { bump(&s, evicted, v, -2) }
            } else {
                log(&s, "\(evicted) is the only nominee and is evicted.")
            }
            await addConfession(&s, evicted, situation: "You have just been evicted from the house.")
            if let i = s.guests.firstIndex(where: { $0.name == evicted }) { s.guests[i].evictedWeek = s.week }
            s.lastHoH = hoh
            s.hoh = nil
            s.nominees = []
            s.week += 1
            s.phase = s.active.count <= 2 ? .finale : .headOfHouse

        case .finale:
            let finalists = active.map { $0.name }
            guard finalists.count == 2 else { s.phase = .finished; break }
            var jury = s.guests.filter { $0.evictedWeek != nil }.sorted { ($0.evictedWeek ?? 0) > ($1.evictedWeek ?? 0) }.prefix(7).map { $0.name }
            if jury.count % 2 == 0, jury.count > 1 { jury.removeLast() }
            var a = 0, b = 0
            for j in jury {
                if rel(s, j, finalists[0]) + Int.random(in: -2...2) >= rel(s, j, finalists[1]) + Int.random(in: -2...2) { a += 1 } else { b += 1 }
            }
            let w = a >= b ? finalists[0] : finalists[1]
            s.winner = w
            log(&s, "Finale: the jury of \(jury.count) votes \(Swift.max(a, b))–\(Swift.min(a, b)). \(w) wins Isolated House.")
            await addConfession(&s, w, situation: "You have just won the whole season.")
            s.phase = .finished

        case .finished:
            break
        }
        if let i = seasons.firstIndex(where: { $0.id == id }) { seasons[i] = s }
    }

    // MARK: Episodes

    /// Screenplay text of one week, built only from what happened in the simulation.
    static func screenplay(_ s: HouseSeason, week: Int) -> String {
        var out: [String] = ["ISOLATED HOUSE — \(s.title.uppercased()) — WEEK \(week)", ""]
        var lastPhase = ""
        for e in s.events where e.week == week {
            if let speaker = e.speaker {
                out += ["INT. ISOLATED HOUSE - CONFESSION ROOM - DAY", "",
                        "\(speaker) sits facing the camera, lapel microphone at the collar, mic pack on the waistband.", "",
                        speaker.uppercased(), e.text, ""]
                lastPhase = ""
            } else {
                if e.phase != lastPhase {
                    out += ["INT. ISOLATED HOUSE - \(e.phase.uppercased()) - DAY", ""]
                    lastPhase = e.phase
                }
                out += [e.text, ""]
            }
        }
        return out.joined(separator: "\n")
    }

    /// Writes a week into Productions as an episode (script and shot list). No video is generated.
    func makeEpisode(_ id: UUID, week: Int) {
        guard let idx = seasons.firstIndex(where: { $0.id == id }) else { return }
        var s = seasons[idx]
        let store = AppStore.shared
        // Every houseguest becomes a custom character whose wardrobe always includes the mic pack.
        for g in s.guests where !store.characters.contains(where: { $0.name == g.name }) {
            var c = FictionalCharacter(name: g.name)
            c.personality = g.bio
            c.wardrobe = "Casual everyday clothes. " + HouseSeason.micNote
            store.characters.append(c)
        }
        var p: Production
        if let existing = store.production(s.productionID) {
            p = existing
        } else {
            p = Production(title: s.title)
            p.kind = .original
            p.style = .documentary
            p.bible = "Reality competition format. Fictional houseguests live in one house with no outside contact. Continuity rule for every scene: each houseguest \(HouseSeason.micNote.lowercased())"
            p.memory = ["All houseguests are fictional.", "Mic rule: " + HouseSeason.micNote]
            p.rightsConfirmed = true
            store.db.productions.insert(p, at: 0)
            s.productionID = p.id
        }
        let script = HouseStore.screenplay(s, week: week)
        var ep = Episode(title: "Week \(week)")
        ep.season = 1
        ep.number = week
        ep.logline = s.events.last { $0.week == week && $0.speaker == nil }?.text ?? ""
        ep.scriptSections = [script]
        ep.shots = Jarvis.shots(fromScript: script, characters: store.characters)
        p.episodes.removeAll { $0.number == week }
        p.episodes.append(ep)
        p.episodes.sort { $0.number < $1.number }
        store.update(p)
        if !s.episodeWeeks.contains(week) { s.episodeWeeks.append(week) }
        seasons[idx] = s
        notice = "Week \(week) is now an episode in Productions → \(p.title): script and shot list. Footage still has to be filmed or imported."
    }

    /// Adds the lapel-mic wardrobe note to every custom character that does not have it yet.
    func addMicPackToAllCharacters() -> Int {
        let store = AppStore.shared
        var list = store.characters
        var n = 0
        for i in list.indices where !list[i].wardrobe.localizedCaseInsensitiveContains("mic pack") {
            list[i].wardrobe = (list[i].wardrobe.isEmpty ? "" : list[i].wardrobe + " ") + HouseSeason.micNote
            n += 1
        }
        if n > 0 { store.characters = list }
        return n
    }
}
