// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// J.A.R.V.I.S. production orchestration (spec §5). ONE shared on-device language model serves
// all 25 departments: each department is a system prompt + output contract + validator, run
// sequentially through a task queue. The model itself is injected through `TextGenerator`
// (the iOS app provides an MLX Swift LM implementation). No network calls exist here.

import Foundation

public protocol TextGenerator: Sendable {
    /// Generate a completion locally. Implementations must never call a remote service.
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Float) async throws -> String
    var modelName: String { get }
}

public enum Department: String, CaseIterable, Codable, Sendable, Identifiable {
    case executiveProducer = "Executive Producer", screenwriter = "Screenwriter", adaptationDirector = "Adaptation Director",
         scriptSupervisor = "Script Supervisor", castingDirector = "Casting Director", actingCoach = "Acting Coach",
         voiceDirector = "Voice Director", director = "Director", cinematographer = "Cinematographer",
         productionDesigner = "Production Designer", costumeDesigner = "Costume Designer", locationScout = "Location Scout",
         storyboardArtist = "Storyboard Artist", animationDirector = "Animation Director", vfxSupervisor = "Visual Effects Supervisor",
         continuitySupervisor = "Continuity Supervisor", soundDesigner = "Sound Designer", musicSupervisor = "Music Supervisor",
         foleyArtist = "Foley Artist", filmEditor = "Film Editor", colorist = "Colorist", qaSupervisor = "Quality Assurance Supervisor",
         marketingDirector = "Marketing Director", archivist = "Archivist", universeSupervisor = "Cinematic Universe Supervisor"
    public var id: String { rawValue }

    public var brief: String {
        switch self {
        case .executiveProducer: "Approve scope, runtime, format and schedule; keep the production inside V0.1.0 limits (≤45 min)."
        case .screenwriter: "Write original screenplay scenes in strict Fountain format with vivid action and natural dialogue."
        case .adaptationDirector: "Analyse source chapters and adapt them to screen faithfully to the chosen preset."
        case .scriptSupervisor: "Check scene numbering, character name consistency, timing and continuity in the script."
        case .castingDirector: "Describe each role's casting needs: age range, look, energy, category."
        case .actingCoach: "Give concise performance notes and parentheticals for each line."
        case .voiceDirector: "Direct vocal delivery: emotion, pace, pitch, volume, pauses, pronunciation."
        case .director: "Break scenes into shots with purposeful coverage and camera language."
        case .cinematographer: "Design lighting, lenses, framing and camera movement for each shot."
        case .productionDesigner: "Describe sets and environments as concise visual prompts."
        case .costumeDesigner: "Define wardrobe per character per scene, tracking changes."
        case .locationScout: "Describe each location's look, era, weather and atmosphere."
        case .storyboardArtist: "Write image-generation prompts for start and end frames of each shot."
        case .animationDirector: "Plan camera motion, facial animation and procedural movement for still-based shots."
        case .vfxSupervisor: "Plan compositing: segmentation, background replacement, shadows, color matching."
        case .continuitySupervisor: "Track wardrobe, props, injuries, positions and lighting across shots; flag conflicts."
        case .soundDesigner: "Design ambience, room tone and sound effects per scene."
        case .musicSupervisor: "Choose score mood, tempo and key per scene."
        case .foleyArtist: "List foley cues (footsteps, cloth, props) with timing."
        case .filmEditor: "Assemble shots into scenes with pacing, transitions and runtime targets."
        case .colorist: "Choose a grade per scene to unify the look."
        case .qaSupervisor: "Verify completeness: every scene has shots, every role is cast, every line has audio."
        case .marketingDirector: "Write a logline, tagline and trailer beat sheet."
        case .archivist: "Summarise the production record for the library and version history."
        case .universeSupervisor: "Check canon against the ZMF Omniverse and flag contradictions without rewriting approved work."
        }
    }

    public var systemPrompt: String {
        "You are J.A.R.V.I.S., the on-device AI production assistant of ZMF Hollywood Studios, acting as the \(rawValue). \(brief) Be concise and concrete. Never claim work was done that was not done."
    }
}

public enum JSONExtraction {
    /// Extract the first balanced JSON object/array from model output (handles ```json fences
    /// and <think> blocks emitted by reasoning models).
    public static func firstJSON(in text: String) -> String? {
        var t = text.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "```json", with: "```")
        let chars = Array(t)
        guard let start = chars.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var depth = 0
        var inString = false
        var escape = false
        for i in start..<chars.count {
            let c = chars[i]
            if inString {
                if escape { escape = false } else if c == "\\" { escape = true } else if c == "\"" { inString = false }
                continue
            }
            if c == "\"" { inString = true }
            else if c == "{" || c == "[" { depth += 1 }
            else if c == "}" || c == "]" { depth -= 1; if depth == 0 { return String(chars[start...i]) } }
        }
        return nil
    }

    public static func decode<T: Decodable>(_ type: T.Type, from text: String) -> T? {
        guard let j = firstJSON(in: text), let d = j.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    public static func stripThinking(_ text: String) -> String {
        text.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "```fountain", with: "").replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct SceneOutline: Codable, Hashable, Sendable {
    public var heading: String
    public var summary: String
    public var characters: [String]
    public var act: String?
}

public struct StoryOutline: Codable, Hashable, Sendable {
    public var title: String
    public var logline: String
    public var genre: String?
    public var scenes: [SceneOutline]
}

public struct ChapterAnalysis: Codable, Hashable, Sendable {
    public var summary: String
    public var characters: [String]?
    public var relationships: [String]?
    public var events: [String]?
    public var locations: [String]?
    public var objects: [String]?
    public var quotes: [String]?
    public var emotion: String?
    public var twists: [String]?
}

public enum ScreenwritingError: Error, LocalizedError {
    case invalidOutline, invalidScene(String), noModel
    public var errorDescription: String? {
        switch self {
        case .invalidOutline: "The language model did not return a valid scene outline after retries."
        case .invalidScene(let h): "Scene could not be validated after retries: \(h)"
        case .noModel: "No on-device language model is installed. Install one in Model Center."
        }
    }
}

/// Validated, act-by-act screenplay writing. Generates *every* scene in the approved outline
/// (spec §7 "Do not stop after Act One"), validating each with the Fountain parser.
public struct Screenwriter: Sendable {
    public let llm: any TextGenerator
    public init(llm: any TextGenerator) { self.llm = llm }

    public static func sceneCount(forMinutes minutes: Double) -> Int { max(2, min(90, Int((minutes / 1.6).rounded()))) }

    public func outline(premise: String, format: ProductionFormat, genre: String, minutes: Double, extra: String = "") async throws -> StoryOutline {
        let n = Screenwriter.sceneCount(forMinutes: minutes)
        let prompt = """
        Create an original \(format.rawValue.lowercased()) in the \(genre) genre, about \(String(format: "%.1f", minutes)) minutes long.
        Premise: \(premise)
        \(extra)
        Return ONLY JSON: {"title": string, "logline": string, "genre": string, "scenes": [{"act": "Act One|Act Two|Act Three", "heading": "INT. PLACE - DAY", "summary": string, "characters": [UPPERCASE NAMES]}]}
        Exactly \(n) scenes. Use 2-6 named characters total. Scene headings must start with INT. or EXT.
        """
        for attempt in 0..<3 {
            let raw = try await llm.generate(system: Department.screenwriter.systemPrompt, prompt: prompt, maxTokens: 300 + n * 90, temperature: attempt == 0 ? 0.7 : 0.5)
            if var o = JSONExtraction.decode(StoryOutline.self, from: raw), !o.scenes.isEmpty {
                o.scenes = o.scenes.map { var s = $0; if !FountainParser.isSceneHeading(s.heading) { s.heading = "INT. " + s.heading.uppercased() }; return s }
                return o
            }
        }
        throw ScreenwritingError.invalidOutline
    }

    public func writeScene(_ s: SceneOutline, number: Int, outline: StoryOutline, previous: String, style: String) async throws -> String {
        let prompt = """
        Screenplay: "\(outline.title)" — \(outline.logline)
        Previous scene ending: \(previous.isEmpty ? "(opening scene)" : String(previous.suffix(500)))
        Write scene \(number): \(s.heading)
        What happens: \(s.summary)
        Characters: \(s.characters.joined(separator: ", "))
        Tone/style: \(style)
        Output ONLY the scene in Fountain format: the scene heading line first, action paragraphs, CHARACTER NAMES in caps on their own line followed by dialogue, (parentheticals) when useful. 120-350 words. No commentary.
        """
        var last = ""
        for attempt in 0..<3 {
            let raw = try await llm.generate(system: Department.screenwriter.systemPrompt, prompt: prompt, maxTokens: 700, temperature: attempt == 0 ? 0.8 : 0.6)
            var text = JSONExtraction.stripThinking(raw)
            if !text.uppercased().hasPrefix("INT") && !text.uppercased().hasPrefix("EXT") && !text.hasPrefix(".") { text = s.heading.uppercased() + "\n\n" + text }
            last = text
            if Screenwriter.validateScene(text) { return text }
        }
        if Screenwriter.validateScene(last, requireDialogue: false) { return last }
        throw ScreenwritingError.invalidScene(s.heading)
    }

    public static func validateScene(_ text: String, requireDialogue: Bool = true) -> Bool {
        let doc = FountainParser.parse(text)
        guard doc.scenes.count >= 1, let first = doc.scenes.first else { return false }
        let hasAction = !first.actionText.isEmpty
        return hasAction && (!requireDialogue || !first.dialogue.isEmpty || first.estimatedSeconds > 10)
    }

    /// Full screenplay from a premise, reporting progress per scene. Every scene is written.
    public func writeScreenplay(outline: StoryOutline, style: String, copyright: String,
                                progress: @Sendable (Int, Int, String) async -> Void) async throws -> String {
        var parts: [String] = ["Title: \(outline.title)", "Credit: Written by J.A.R.V.I.S. for", "Author: ZMF Hollywood Studios", "Copyright: \(copyright)", ""]
        var currentAct: String?
        var previous = ""
        for (i, s) in outline.scenes.enumerated() {
            try Task.checkCancellation()
            await progress(i, outline.scenes.count, s.heading)
            if let act = s.act, act != currentAct { parts.append("# \(act)"); parts.append(""); currentAct = act }
            let scene = try await writeScene(s, number: i + 1, outline: outline, previous: previous, style: style)
            parts.append(scene); parts.append("")
            previous = scene
        }
        await progress(outline.scenes.count, outline.scenes.count, "Complete")
        parts.append("FADE OUT.")
        return FountainParser.format(FountainParser.parse(parts.joined(separator: "\n")))
    }

    /// Chapter-aware analysis (one chapter per call) feeding the story bible.
    public func analyze(chapter: Chapter, bookTitle: String) async throws -> ChapterAnalysis? {
        let excerpt = String(chapter.text.prefix(9000))
        let prompt = """
        Book: \(bookTitle). Chapter: \(chapter.title).
        Text:
        \(excerpt)
        Return ONLY JSON: {"summary": "3 sentences", "characters": [names], "relationships": ["A — B: relation"], "events": [short events in order], "locations": [places], "objects": [important objects], "quotes": [up to 3 short memorable dialogue lines], "emotion": "emotional beat", "twists": [plot twists or reveals]}
        """
        let raw = try await llm.generate(system: Department.adaptationDirector.systemPrompt, prompt: prompt, maxTokens: 600, temperature: 0.3)
        return JSONExtraction.decode(ChapterAnalysis.self, from: raw)
    }

    /// Adaptation outline built from analysed chapter notes (never the whole novel at once).
    public func adaptationOutline(bible: StoryBible, preset: AdaptationPreset, format: ProductionFormat, minutes: Double) async throws -> StoryOutline {
        let digest = bible.notes.map { "Ch \($0.index + 1) \($0.title): \($0.summary)" }.joined(separator: "\n")
        let cast = bible.characters.prefix(12).map(\.name).joined(separator: ", ")
        return try await outline(premise: "Adapt the book \"\(bible.sourceTitle)\". Chapter digest:\n\(String(digest.prefix(7000)))\nMain characters: \(cast)",
                                 format: format, genre: "adaptation", minutes: minutes,
                                 extra: "Adaptation approach: \(preset.instruction) Cover the WHOLE book from beginning to end, distributing scenes across all acts.")
    }

    /// Natural-language revision of one scene (e.g. "make the scene more emotional").
    public func revise(scene: String, instruction: String) async throws -> String {
        let raw = try await llm.generate(system: Department.screenwriter.systemPrompt,
                                         prompt: "Revise this Fountain scene. Instruction: \(instruction)\nKeep the same scene heading and characters unless told otherwise. Output ONLY the revised scene in Fountain.\n\n\(scene)",
                                         maxTokens: 800, temperature: 0.7)
        let text = JSONExtraction.stripThinking(raw)
        return Screenwriter.validateScene(text, requireDialogue: false) ? text : scene
    }
}

// MARK: - Natural-language production commands (spec §21)

public enum ProductionCommand: Equatable, Sendable {
    case regenerateShot, moreEmotional, changeCameraAngle, replaceActor, rewriteDialogue, changeLighting,
         moreRealistic, preserveExceptSelected, approveScene, continueProduction, unknown(String)

    public static func parse(_ text: String) -> ProductionCommand {
        let t = text.lowercased()
        if t.contains("regenerate") { return .regenerateShot }
        if t.contains("emotional") { return .moreEmotional }
        if t.contains("camera") || t.contains("angle") { return .changeCameraAngle }
        if t.contains("replace") && t.contains("actor") { return .replaceActor }
        if t.contains("rewrite") || t.contains("dialogue") { return .rewriteDialogue }
        if t.contains("lighting") || t.contains("light") { return .changeLighting }
        if t.contains("realistic") { return .moreRealistic }
        if t.contains("preserve") || t.contains("except") { return .preserveExceptSelected }
        if t.contains("approve") { return .approveScene }
        if t.contains("continue") { return .continueProduction }
        return .unknown(text)
    }
}
