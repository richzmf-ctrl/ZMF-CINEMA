// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Production database model. Mirrors Mago Studio's Project → Shot → Track → Clip → Asset
// hierarchy (docs-public/architecture.md §4) and adds the book/screenplay/casting/voice
// records the mobile edition needs. Every record is Codable and stored on disk by the app's
// ProductionStore (JSON documents inside the iOS app sandbox with file protection).

import Foundation

public typealias ID = UUID

// MARK: - Implementation status (spec §31)

public enum ImplementationStatus: String, Codable, CaseIterable, Sendable {
    case deviceVerified = "Implemented and device verified"
    case needsDeviceVerification = "Implemented but device verification required"
    case experimental = "Experimental"
    case unsupported = "Unsupported on target hardware"
    case notImplemented = "Not yet implemented"
}

// MARK: - Production

public enum ProductionFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case featureFilm = "Feature film"
    case televisionSeries = "Television series"
    case limitedSeries = "Limited series"
    case shortFilm = "Short film"
    case microdrama = "Microdrama"
    case documentary = "Documentary"
    case realityCompetition = "Reality competition show"
    case animatedFilm = "Animated film"
    case musicVideo = "Music video"
    case commercial = "Commercial"
    case trailer = "Trailer"
    case cinematicUniverse = "Original cinematic universe production"
    public var id: String { rawValue }
    public var isEpisodic: Bool { [.televisionSeries, .limitedSeries, .microdrama, .realityCompetition].contains(self) }
    public var defaultRuntimeMinutes: Double {
        switch self {
        case .featureFilm, .cinematicUniverse, .animatedFilm: return 45
        case .televisionSeries, .limitedSeries, .documentary, .realityCompetition: return 22
        case .shortFilm: return 8
        case .microdrama: return 2
        case .musicVideo: return 3.5
        case .commercial: return 0.5
        case .trailer: return 1.5
        }
    }
}

public enum CreationMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case book = "A · Book to Production"
    case prompt = "B · Prompt to Production"
    case screenplay = "C · Screenplay to Production"
    case footage = "D · Existing Footage to Production"
    case hybrid = "E · Hybrid Live Action and Digital Actors"
    case autonomous = "F · Autonomous AI Production"
    public var id: String { rawValue }
}

public enum AspectRatio: String, Codable, CaseIterable, Sendable, Identifiable {
    case widescreen = "16:9"
    case vertical = "9:16"
    case scope = "2.39:1"
    case square = "1:1"
    public var id: String { rawValue }
    /// Width / height.
    public var value: Double {
        switch self { case .widescreen: 16.0 / 9.0; case .vertical: 9.0 / 16.0; case .scope: 2.39; case .square: 1 }
    }
}

public enum ProductionStatus: String, Codable, CaseIterable, Sendable {
    case development = "Development"
    case writing = "Writing"
    case casting = "Casting"
    case preProduction = "Pre-production"
    case production = "Production"
    case postProduction = "Post-production"
    case finalCut = "Final Cut"
}

public struct Production: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var title: String
    public var genre: String = "Drama"
    public var synopsis: String = ""
    public var visualStyle: String = "Cinematic, naturalistic lighting, shallow depth of field"
    public var format: ProductionFormat = .shortFilm
    public var mode: CreationMode = .prompt
    public var runtimeTargetMinutes: Double = 8
    public var aspectRatio: AspectRatio = .widescreen
    public var status: ProductionStatus = .development
    public var copyright: String = ""
    public var adaptationRightsConfirmed: Bool = false
    public var adaptationPreset: AdaptationPreset? = nil
    public var sourcePrompt: String = ""
    public var universeID: ID? = nil
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var episodes: [Episode] = []
    public var screenplay: Screenplay = Screenplay()
    public var characters: [CharacterRole] = []
    public var casting: [CastingAssignment] = []
    public var props: [String] = []
    public var locations: [String] = []
    public var shots: [Shot] = []
    public var storyBible: StoryBible? = nil
    public var timeline: Timeline = Timeline()
    public var finalCutPath: String? = nil
    public var finalCutApproved: Bool = false
    public var pipeline: PipelineState = PipelineState()

    public static let maxRuntimeMinutes: Double = 45

    public init(title: String, format: ProductionFormat = .shortFilm, mode: CreationMode = .prompt) {
        self.title = title
        self.format = format
        self.mode = mode
        self.runtimeTargetMinutes = min(format.defaultRuntimeMinutes, Production.maxRuntimeMinutes)
        self.copyright = "© \(Calendar(identifier: .gregorian).component(.year, from: Date())) ZMF Hollywood Studios"
    }

    public static func == (a: Production, b: Production) -> Bool { a.id == b.id && a.updatedAt == b.updatedAt }
    public func hash(into h: inout Hasher) { h.combine(id); h.combine(updatedAt) }

    /// Clamp per V0.1.0 scope (spec §6: assembled runtime ≤ 45 minutes).
    public mutating func clampRuntime() { runtimeTargetMinutes = max(0.25, min(runtimeTargetMinutes, Production.maxRuntimeMinutes)) }

    public func assignment(for characterID: ID) -> CastingAssignment? { casting.first { $0.characterID == characterID } }
    public func character(named name: String) -> CharacterRole? {
        characters.first { CharacterExtractor.aliasesMatch($0.name, name) || $0.aliases.contains { CharacterExtractor.aliasesMatch($0, name) } }
    }
}

public struct Episode: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var season: Int = 1
    public var number: Int
    public var title: String
    public var sceneNumbers: [Int] = []
    public init(number: Int, title: String) { self.number = number; self.title = title }
}

// MARK: - Screenplay

public struct ScreenplayRevision: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var date: Date = Date()
    public var note: String
    public var fountain: String
    public init(note: String, fountain: String) { self.note = note; self.fountain = fountain }
}

public struct Screenplay: Codable, Hashable, Sendable {
    public var fountain: String = ""
    public var revisions: [ScreenplayRevision] = []
    public init(fountain: String = "") { self.fountain = fountain }
    public var document: ScreenplayDocument { FountainParser.parse(fountain) }
    public mutating func revise(_ text: String, note: String) {
        guard text != fountain else { return }
        if !fountain.isEmpty { revisions.append(ScreenplayRevision(note: note, fountain: fountain)) }
        if revisions.count > 50 { revisions.removeFirst(revisions.count - 50) }
        fountain = text
    }
}

// MARK: - Characters & casting

public enum RoleCategory: String, Codable, CaseIterable, Sendable {
    case main = "Main cast"
    case supporting = "Supporting cast"
    case recurring = "Recurring cast"
    case guest = "Guest cast"
    case background = "Background cast"
    case voiceOnly = "Voice-only cast"
    case stuntDouble = "Stunt or digital-double"
}

public struct CharacterRole: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var name: String
    public var aliases: [String] = []
    public var category: RoleCategory = .supporting
    public var speaking: Bool = true
    public var lineCount: Int = 0
    public var sceneNumbers: [Int] = []
    public var description: String = ""
    public var wardrobe: String = ""
    public var userApprovedAliases: Bool = false
    public init(name: String) { self.name = name }
}

public struct CastingAssignment: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var characterID: ID
    public var actorID: ID
    public var locked: Bool = true
    public var wardrobeOverride: String = ""
    public init(characterID: ID, actorID: ID, locked: Bool = true) {
        self.characterID = characterID; self.actorID = actorID; self.locked = locked
    }
}

// MARK: - Digital actors

public enum PerformanceMethod: String, Codable, CaseIterable, Sendable {
    case recorded = "Recorded performance"
    case avatar = "Avatar performance (procedural animation)"
    case imageBased = "Image-based performance"
    case referenceGenerated = "Reference-driven generated performance"
    case hybridComposite = "Hybrid composited performance"
}

public enum ActorRepresentation: String, Codable, CaseIterable, Sendable {
    case referenceBased = "Reference-based generation"
    case composited = "Composited performance"
    case animatedAvatar = "Animated avatar"
    case fullyGenerated = "Fully generated actor"
}

public struct ConsentRecord: Codable, Hashable, Sendable {
    public var performerName: String = ""
    public var isSelf: Bool = true
    public var appearanceConsent: Bool = false
    public var voiceConsent: Bool = false
    public var usageScope: String = "Personal, non-commercial ZMF productions"
    public var grantedAt: Date? = nil
    public var revokedAt: Date? = nil
    public init() {}
    public var isActive: Bool { revokedAt == nil && grantedAt != nil }
    public var allowsAppearance: Bool { isActive && appearanceConsent }
    public var allowsVoice: Bool { isActive && voiceConsent }
}

public enum ReferenceKind: String, Codable, CaseIterable, Sendable {
    case front = "Front-facing", side = "Side profile", fullBody = "Full body", expression = "Expression", other = "Other"
}

public struct ReferenceMedia: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var kind: ReferenceKind
    public var fileName: String
    public var isVideo: Bool = false
    public init(kind: ReferenceKind, fileName: String, isVideo: Bool = false) { self.kind = kind; self.fileName = fileName; self.isVideo = isVideo }
}

public struct AppearanceControls: Codable, Hashable, Sendable {
    public var hairstyle = ""
    public var hairColor = ""
    public var makeup = ""
    public var clothing = ""
    public var costume = ""
    public var expression = "neutral"
    public var accessories = ""
    public var lighting = "soft cinematic key light"
    public init() {}
    public var promptFragment: String {
        [hairstyle.isEmpty ? nil : "\(hairstyle) hairstyle", hairColor.isEmpty ? nil : "\(hairColor) hair",
         makeup.isEmpty ? nil : "\(makeup) makeup", clothing.isEmpty ? nil : "wearing \(clothing)",
         costume.isEmpty ? nil : "\(costume) costume", expression.isEmpty ? nil : "\(expression) expression",
         accessories.isEmpty ? nil : accessories, lighting.isEmpty ? nil : lighting]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

public struct VoiceSample: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var fileName: String
    public var durationSeconds: Double
    public var report: AudioQualityReport?
    public init(fileName: String, durationSeconds: Double, report: AudioQualityReport? = nil) {
        self.fileName = fileName; self.durationSeconds = durationSeconds; self.report = report
    }
}

public enum VoiceEngineKind: String, Codable, Sendable {
    /// MOSS-TTS-Nano reference-conditioned synthesis — genuine zero-shot voice cloning.
    case mossClone = "MOSS-TTS-Nano reference-conditioned cloning"
    /// AVSpeechSynthesizer — standard system TTS, explicitly NOT voice cloning.
    case systemTTS = "Standard iOS system speech (not cloning)"
}

public struct VoiceProfile: Codable, Hashable, Sendable {
    public var samples: [VoiceSample] = []
    /// Combined, cleaned conditioning clip (mono 48 kHz WAV) in the actor folder.
    public var conditioningFile: String? = nil
    /// Encoded MOSS reference codes ([frames][16]) — the extracted conditioning data.
    public var referenceCodesFile: String? = nil
    public var preferredEngine: VoiceEngineKind = .mossClone
    public var systemVoiceIdentifier: String? = nil
    public init() {}
    public var hasCloneConditioning: Bool { referenceCodesFile != nil || conditioningFile != nil }
}

public struct ActorProfile: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var name: String
    public var actorCode: String
    public var references: [ReferenceMedia] = []
    public var appearanceDescriptors: String = ""
    public var hairAndWardrobe: String = ""
    public var expressionNotes: String = ""
    public var movementNotes: String = ""
    public var performanceStyle: String = "Grounded, naturalistic"
    public var appearance = AppearanceControls()
    public var voice = VoiceProfile()
    public var consent = ConsentRecord()
    public var representation: ActorRepresentation = .referenceBased
    public var createdAt = Date()
    public init(name: String) {
        self.name = name
        self.actorCode = "ZMF-" + String(UUID().uuidString.prefix(6))
    }
    public var identityPrompt: String {
        [appearanceDescriptors, hairAndWardrobe, appearance.promptFragment].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

// MARK: - Shots

public enum ShotSize: String, Codable, CaseIterable, Sendable {
    case extremeCloseUp = "Extreme close-up", closeUp = "Close-up", medium = "Medium shot", wide = "Wide shot",
         establishing = "Establishing shot", overShoulder = "Over-the-shoulder", pov = "Point-of-view"
}

public enum CameraMove: String, Codable, CaseIterable, Sendable {
    case locked = "Locked off", pushIn = "Dolly-style push in", pullOut = "Dolly-style pull out",
         panLeft = "Pan left", panRight = "Pan right", tracking = "Tracking", handheld = "Handheld", crane = "Crane up"
}

public enum RenderBackend: String, Codable, CaseIterable, Sendable {
    case imageGeneration = "A · Local image generation (Core ML Stable Diffusion)"
    case imageToMotion = "B · Image-to-motion (procedural camera + facial animation)"
    case liveAction = "C · Live-action transformation (Vision segmentation + Core Image)"
    case videoGeneration = "D · Experimental local video generation"
    case hybrid = "E · Hybrid cinematic production"
    public var status: ImplementationStatus {
        switch self {
        case .imageGeneration, .imageToMotion, .liveAction, .hybrid: return .needsDeviceVerification
        case .videoGeneration: return .unsupported
        }
    }
}

public enum ShotApproval: String, Codable, Sendable { case pending, approved, rejected }

public struct ShotVersion: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var createdAt = Date()
    public var frameFile: String?       // storyboard / start frame image
    public var endFrameFile: String?
    public var clipFile: String?        // rendered .mov
    public var audioFile: String?       // dialogue mix for this shot
    public var method: PerformanceMethod
    public var backend: RenderBackend
    public var note: String
    public var seed: UInt32 = 0
    public init(method: PerformanceMethod, backend: RenderBackend, note: String) {
        self.method = method; self.backend = backend; self.note = note
    }
}

public struct DialogueLine: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var character: String
    public var text: String
    public var parenthetical: String? = nil
    public var audioFile: String? = nil
    public var engine: VoiceEngineKind? = nil
    public var durationSeconds: Double? = nil
    public init(character: String, text: String, parenthetical: String? = nil) {
        self.character = character; self.text = text; self.parenthetical = parenthetical
    }
}

public struct Shot: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var code: String                   // e.g. "S03-02"
    public var sceneNumber: Int
    public var index: Int
    public var duration: Double
    public var cast: [String]
    public var dialogue: [DialogueLine]
    public var performance: String
    public var size: ShotSize
    public var move: CameraMove
    public var location: String
    public var interior: Bool
    public var timeOfDay: String
    public var lighting: String
    public var costumes: String
    public var props: [String]
    public var action: String
    public var generationPrompt: String
    public var continuityNotes: [String] = []
    public var backend: RenderBackend = .imageToMotion
    public var method: PerformanceMethod = .imageBased
    public var versions: [ShotVersion] = []
    public var pinnedVersionID: ID? = nil
    /// Mago "shot lock": an approved shot is skipped by batch generation and never re-pinned.
    public var locked: Bool = false
    public var approval: ShotApproval = .pending
    public var sourceFootageFile: String? = nil

    public init(code: String, sceneNumber: Int, index: Int, duration: Double, cast: [String], dialogue: [DialogueLine],
                performance: String, size: ShotSize, move: CameraMove, location: String, interior: Bool,
                timeOfDay: String, lighting: String, costumes: String, props: [String], action: String, generationPrompt: String) {
        self.code = code; self.sceneNumber = sceneNumber; self.index = index; self.duration = duration; self.cast = cast
        self.dialogue = dialogue; self.performance = performance; self.size = size; self.move = move; self.location = location
        self.interior = interior; self.timeOfDay = timeOfDay; self.lighting = lighting; self.costumes = costumes
        self.props = props; self.action = action; self.generationPrompt = generationPrompt
    }

    public var pinnedVersion: ShotVersion? {
        if let pid = pinnedVersionID, let v = versions.first(where: { $0.id == pid }) { return v }
        return versions.last
    }

    /// Add a new take. Locked shots keep their pinned version (Mago shot-lock semantics).
    public mutating func addVersion(_ v: ShotVersion) {
        versions.append(v)
        if !locked { pinnedVersionID = v.id }
    }

    public mutating func rollback(to versionID: ID) {
        guard versions.contains(where: { $0.id == versionID }) else { return }
        pinnedVersionID = versionID
    }
}

// MARK: - Render profiles (spec §14)

public enum RenderProfile: String, Codable, CaseIterable, Sendable, Identifiable {
    case quickPreview = "Quick Preview"
    case standard = "Standard Production"
    case cinematic = "Cinematic"
    case hybridLiveAction = "Hybrid Live Action"
    public var id: String { rawValue }

    /// Native AI generation size (Stable Diffusion 2.1 base works at 512×512 latent 64×64).
    public var nativeGenerationSize: Int { 512 }
    public var diffusionSteps: Int {
        switch self { case .quickPreview: 8; case .standard: 20; case .cinematic: 30; case .hybridLiveAction: 20 }
    }
    public var guidanceScale: Float { self == .quickPreview ? 6 : 7.5 }
    /// Composition/export size — NOT native generation resolution (spec §14).
    public var exportHeight: Int {
        switch self { case .quickPreview: 480; case .standard: 1080; case .cinematic: 1080; case .hybridLiveAction: 2160 }
    }
    public var upscale: Bool { self == .cinematic || self == .hybridLiveAction }
    public var summary: String {
        switch self {
        case .quickPreview: "Low-resolution previews · \(diffusionSteps) diffusion steps · lowest memory"
        case .standard: "Shot-by-shot · \(diffusionSteps) steps · \(exportHeight)p composition"
        case .cinematic: "Highest verified quality · \(diffusionSteps) steps · Lanczos upscale · longer renders"
        case .hybridLiveAction: "Authentic iPhone footage first · AI elements composited · up to 4K export"
        }
    }
    public var resolutionDisclosure: String {
        "Native AI generation: \(nativeGenerationSize)×\(nativeGenerationSize). Final export: \(exportHeight)p" +
            (upscale ? " (upscaled, not native AI resolution)." : ".")
    }
}

// MARK: - Story bible (spec §7)

public struct BibleCharacter: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var description: String = ""
    public var relationships: [String] = []
    public var arc: String = ""
    public var mentions: Int = 0
    public var chapters: [Int] = []
    public init(name: String) { self.name = name }
}

public struct ChapterNotes: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var title: String
    public var summary: String = ""
    public var events: [String] = []
    public var locations: [String] = []
    public var objects: [String] = []
    public var dialogueReferences: [String] = []
    public var emotionalBeat: String = ""
    public var twists: [String] = []
    public var analyzedByLLM: Bool = false
    public init(index: Int, title: String) { self.index = index; self.title = title }
}

public struct StoryBible: Codable, Hashable, Sendable {
    public var sourceTitle: String
    public var chapters: [Chapter] = []
    public var notes: [ChapterNotes] = []
    public var characters: [BibleCharacter] = []
    public var locations: [String] = []
    public var objects: [String] = []
    public var subplots: [String] = []
    public var timeline: [String] = []
    public init(sourceTitle: String) { self.sourceTitle = sourceTitle }

    public struct SearchHit: Hashable, Sendable { public var chapter: Int; public var excerpt: String }

    /// Local full-text search across chapters (story bible search, spec §7).
    public func search(_ query: String, limit: Int = 30) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for ch in chapters {
            var searchRange = ch.text.startIndex..<ch.text.endIndex
            while let r = ch.text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
                let lo = ch.text.index(r.lowerBound, offsetBy: -80, limitedBy: ch.text.startIndex) ?? ch.text.startIndex
                let hi = ch.text.index(r.upperBound, offsetBy: 80, limitedBy: ch.text.endIndex) ?? ch.text.endIndex
                hits.append(SearchHit(chapter: ch.index, excerpt: "…" + ch.text[lo..<hi].replacingOccurrences(of: "\n", with: " ") + "…"))
                if hits.count >= limit { return hits }
                searchRange = r.upperBound..<ch.text.endIndex
            }
        }
        return hits
    }
}

public struct Chapter: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var title: String
    public var text: String
    public init(index: Int, title: String, text: String) { self.index = index; self.title = title; self.text = text }
    public var wordCount: Int { text.split(whereSeparator: { $0.isWhitespace }).count }
}

public enum AdaptationPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case faithful = "Faithful adaptation", condensed = "Condensed adaptation", modern = "Modern adaptation",
         holiday = "Holiday adaptation", television = "Television adaptation", feature = "Feature film adaptation",
         alternateUniverse = "Alternate-universe adaptation"
    public var id: String { rawValue }
    public var instruction: String {
        switch self {
        case .faithful: "Stay faithful to the source: keep events, order, and as much original dialogue as fits."
        case .condensed: "Condense: merge minor scenes and characters, keep the core plot and emotional arc."
        case .modern: "Transpose the story into the present day with contemporary settings and speech."
        case .holiday: "Reframe the story around a winter holiday season with warm, festive atmosphere."
        case .television: "Structure for television: cold opens, act breaks and episode cliffhangers."
        case .feature: "Structure as a feature film in three acts with a clear climax."
        case .alternateUniverse: "Create an alternate-universe version: same characters, a changed world premise."
        }
    }
}
