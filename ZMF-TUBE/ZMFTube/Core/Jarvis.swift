import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum Department: String, CaseIterable, Identifiable, Codable {
    case jarvis = "J.A.R.V.I.S."
    case executiveProducer = "Executive Producer", screenwriter = "Screenwriter", casting = "Casting Director"
    case director = "Director", cinematographer = "Cinematographer", actingCoach = "Acting Coach"
    case productionDesigner = "Production Designer", costume = "Costume Designer", continuity = "Continuity Supervisor"
    case voiceDirector = "Voice Director", vfx = "Visual Effects Supervisor", editor = "Film Editor"
    case sound = "Sound Designer", qc = "Quality Control", release = "Release Manager"
    var id: String { rawValue }

    var instructions: String {
        let base = "You are part of ZMF Studios' fully on-device production team inside the ZMF TUBE iPhone app. Be concise, practical and honest. Never claim a video, voice or image has been generated unless the app tells you it has. All characters are fictional; never invent facts about real people or real family members."
        let role: String
        switch self {
        case .jarvis: role = "You are J.A.R.V.I.S., the studio's coordinating assistant. Route work to departments, summarize status and troubleshoot."
        case .executiveProducer: role = "You are the Executive Producer. Prioritize scope, schedule and what is feasible on one iPhone."
        case .screenwriter: role = "You are the Screenwriter. Write in standard screenplay format: scene headings (INT./EXT.), action lines, CHARACTER NAMES in caps before dialogue. Write original material only; do not reproduce dialogue from existing shows."
        case .casting: role = "You are the Casting Director. Match fictional roles to available approved digital actors and explain the fit."
        case .director: role = "You are the Director. Break scenes into shots with framing, blocking and performance notes."
        case .cinematographer: role = "You are the Cinematographer. Specify lens feel, camera angle, movement and lighting for photorealistic live action."
        case .actingCoach: role = "You are the Acting Coach. Describe emotional beats, gestures, timing and physical performance."
        case .productionDesigner: role = "You are the Production Designer. Describe realistic sets, materials and props consistently across episodes."
        case .costume: role = "You are the Costume Designer. Specify realistic wardrobe for each character and keep it consistent."
        case .continuity: role = "You are the Continuity Supervisor. Track appearance, costume, location and story continuity and flag contradictions."
        case .voiceDirector: role = "You are the Voice Director. Give delivery notes: pace, emotion, emphasis and pauses."
        case .vfx: role = "You are the VFX Supervisor. Plan supernatural effects that can be composited realistically."
        case .editor: role = "You are the Film Editor. Plan cut order, pacing and transitions."
        case .sound: role = "You are the Sound Designer. Plan ambience, effects and music cues using only authorized music."
        case .qc: role = "You are Quality Control. Check for identity drift, anatomy errors, continuity breaks and rights issues."
        case .release: role = "You are the Release Manager. Write titles, descriptions and schedules. Never invent view counts or engagement."
        }
        return base + "\n" + role
    }
}

enum JarvisError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self { case .unavailable(let why): return "On-device language model unavailable: \(why)" }
    }
}

struct ChatMessage: Identifiable, Codable, Hashable {
    var id = UUID()
    var fromUser: Bool
    var department: Department
    var text: String
    var date = Date()
}

/// J.A.R.V.I.S. Mobile Intelligence. One shared on-device model, many departments (separate instructions + memory).
enum Jarvis {
    static var availabilityDescription: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            if case .available = model.availability { return "Available — Apple on-device foundation model" }
            if case .unavailable(let reason) = model.availability { return "Unavailable: \(String(describing: reason))" }
            return "Unknown availability"
        }
        return "Requires iOS 26 with Apple Intelligence enabled"
        #else
        return "This build's SDK lacks FoundationModels (build with Xcode 26)"
        #endif
    }

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// Single-turn generation with department instructions + compact memory.
    static func ask(_ prompt: String, department: Department, memory: [String] = []) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard isAvailable else { throw JarvisError.unavailable(availabilityDescription) }
            let mem = memory.suffix(12).joined(separator: "\n- ")
            let instructions = department.instructions + (mem.isEmpty ? "" : "\nProduction memory:\n- " + mem)
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return response.content
        }
        #endif
        throw JarvisError.unavailable(availabilityDescription)
    }

    /// Single-turn generation with caller-supplied instructions (used by the SMP player brains).
    static func respond(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard isAvailable else { throw JarvisError.unavailable(availabilityDescription) }
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return response.content
        }
        #endif
        throw JarvisError.unavailable(availabilityDescription)
    }

    /// Long-form script generation: writes in sections, carrying a continuity summary between calls so the
    /// small context window never truncates the episode.
    static func writeScriptSection(production: Production, episode: Episode, sectionIndex: Int, totalSections: Int,
                                   cast: String, beat: String? = nil) async throws -> (section: String, summary: String) {
        let beatText = beat ?? ""
        let beatLine = beatText.isEmpty ? "Continue the story naturally." : "This section must dramatize these story events, in order: " + beatText
        let prompt = """
        Production: \(production.title) — style: \(production.style.rawValue), mode: \(production.mode.rawValue).
        Series bible: \(production.bible)
        Cast (fictional characters → actors): \(cast)
        Episode S\(episode.season)E\(episode.number) "\(episode.title)". Logline: \(episode.logline)
        Story so far in this episode: \(episode.continuitySummary.isEmpty ? "(beginning of episode)" : episode.continuitySummary)
        Write section \(sectionIndex + 1) of \(totalSections) (about 1–2 pages, roughly 90 seconds of screen time).
        \(beatLine)
        \(sectionIndex == totalSections - 1 ? "Bring the episode to a satisfying ending with a hook for the next episode." : "End on a moment that leads into the next section.")
        Use only original dialogue.
        """
        let section = try await ask(prompt, department: .screenwriter, memory: production.memory)
        let summaryPrompt = "Summarize the episode so far in under 120 words for continuity, including who is where, what changed and open threads.\n\nPrevious summary: \(episode.continuitySummary)\n\nNew section:\n\(section.prefix(3500))"
        let summary = try await ask(summaryPrompt, department: .continuity)
        return (section, summary)
    }

    /// Parses screenplay text into shots heuristically (scene headings + dialogue blocks).
    static func shots(fromScript script: String, characters: [FictionalCharacter]) -> [Shot] {
        var shots: [Shot] = []
        var current: Shot? = nil
        var pendingSpeaker: String? = nil
        let byName = Dictionary(characters.map { ($0.name.uppercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
        func flush() { if let c = current { shots.append(c) }; current = nil }

        for rawLine in script.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { pendingSpeaker = nil; continue }
            let upper = line.uppercased()
            if upper.hasPrefix("INT.") || upper.hasPrefix("EXT.") || upper.hasPrefix("INT/EXT") {
                flush()
                current = Shot(heading: line)
                pendingSpeaker = nil
                continue
            }
            if current == nil { current = Shot(heading: "UNTITLED SCENE") }
            let cleanedSpeaker = upper.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespaces) ?? upper
            if line == upper, line.count <= 32, line.rangeOfCharacter(from: .letters) != nil, !line.hasSuffix(":") || line.count < 20 {
                pendingSpeaker = cleanedSpeaker.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                continue
            }
            if let sp = pendingSpeaker {
                if line.hasPrefix("(") { continue } // parenthetical
                var dl = DialogueLine(characterID: byName[sp], speaker: sp.capitalized, text: line)
                if var c = current {
                    if let id = dl.characterID, !c.characterIDs.contains(id) { c.characterIDs.append(id) }
                    // Start a new shot every ~3 dialogue lines so shots stay short (2–5 s targets).
                    if c.dialogue.count >= 3 {
                        shots.append(c)
                        var next = Shot(heading: c.heading)
                        next.locationID = c.locationID
                        c = next
                    }
                    dl.text = dl.text.replacingOccurrences(of: "\"", with: "")
                    c.dialogue.append(dl)
                    c.targetDuration = max(3, Double(c.dialogue.map { $0.text.split(separator: " ").count }.reduce(0, +)) / 2.6)
                    current = c
                }
                continue
            }
            if var c = current {
                c.description += (c.description.isEmpty ? "" : " ") + line
                current = c
            }
        }
        flush()
        return shots
    }
}
