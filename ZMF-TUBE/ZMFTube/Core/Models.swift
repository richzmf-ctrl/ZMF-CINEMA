import Foundation
import CoreGraphics

// MARK: - Honest implementation status

enum ImplementationStatus: String, Codable, CaseIterable {
    case testedOnDevice = "Implemented and tested on physical iPhone"
    case implementedNotDeviceTested = "Implemented — not device-tested"
    case experimental = "Experimental"
    case incomplete = "Incomplete"
    case hardwareIncompatible = "Hardware incompatible"
    case restrictedByIOS = "Restricted by iOS"
    case missingModel = "Missing compatible model"
}

// MARK: - Streaming network

enum VideoOrigin: String, Codable, CaseIterable {
    case imported = "Imported"
    case filmed = "Filmed on iPhone"
    case generated = "AI generated"
    case composited = "Composited"
    case edited = "Edited / assembled"
    case gameplayRender = "Rendered from real gameplay"
    case reference = "External reference link"
}

enum RightsStatus: String, Codable, CaseIterable {
    case ownedOriginal = "My original work"
    case authorized = "Authorized by rights holder"
    case licensed = "Licensed"
    case referenceOnly = "Reference only (not for adaptation)"
    case unknown = "Unknown — verify before use"
}

struct Provenance: Codable, Hashable {
    var source: String = ""
    var rights: RightsStatus = .unknown
    var notes: String = ""
    var importedAt: Date = Date()
}

enum Visibility: String, Codable, CaseIterable {
    case privateVideo = "Private"
    case scheduled = "Scheduled"
    case published = "Published (local network)"
}

struct VideoItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var details: String = ""
    var fileName: String?            // relative to Media dir; nil for reference links
    var thumbnailFileName: String?
    var externalURL: String?         // YouTube or other reference link (never downloaded)
    var duration: Double = 0
    var width: Double = 0
    var height: Double = 0
    var createdAt = Date()
    var channelID: UUID?
    var productionID: UUID?
    var season: Int?
    var episode: Int?
    var origin: VideoOrigin = .imported
    var provenance = Provenance()
    var visibility: Visibility = .published
    var releaseDate: Date?
    var isShort: Bool = false
    var liked: Bool = false
    var localPlays: Int = 0
    var playbackSupported: Bool = true

    var isVertical: Bool { height > width }
    var isReleased: Bool {
        switch visibility {
        case .published: return true
        case .privateVideo: return false
        case .scheduled: return (releaseDate ?? .distantFuture) <= Date()
        }
    }
}

struct WeightedInterest: Codable, Hashable, Identifiable {
    var id = UUID()
    var category: ContentCategory
    var weight: Double
}

enum ContentCategory: String, Codable, CaseIterable, Identifiable {
    case dailyVlogs = "Daily vlogs", gaming = "Gaming", minecraft = "Minecraft", storytime = "Storytime"
    case podcasts = "Podcasts", asmr = "ASMR", comedy = "Comedy", music = "Music", travel = "Travel"
    case virtualIRL = "Virtual IRL", educational = "Educational", documentaries = "Documentaries"
    case shortFilms = "Short films", familyVlogs = "Family vlogs", fantasyRoleplay = "Fantasy roleplay"
    case challenges = "Original challenges", reality = "Reality competitions", behindTheScenes = "Behind the scenes"
    case productionUpdates = "Production updates", shorts = "Shorts", technology = "Technology"
    case cooking = "Cooking", fitness = "Fitness", lifestyle = "Lifestyle", horror = "Horror storytelling"
    case romance = "Romance storytelling", collaborations = "Creator collaborations", reaction = "Reaction (authorized material)"
    var id: String { rawValue }
}

struct Channel: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var handle: String
    var bio: String = ""
    var personality: String = ""
    var interests: [WeightedInterest] = []
    var uploadEveryDays: Int = 7
    var actorID: UUID?
    var characterID: UUID?
    var colorHex: String = "E11D2E"
    var isAICreator: Bool = false
    var isLaunchPack: Bool = false
    var isOwnerChannel: Bool = false
    var portraitGenerated: Bool = false
    var bannerGenerated: Bool = false
    var memory: [String] = []
    var goals: [String] = []
    var friendIDs: [UUID] = []
    var ideas: [String] = []
    var createdAt = Date()
}

struct Comment: Identifiable, Codable, Hashable {
    var id = UUID()
    var videoID: UUID
    var author: String
    var text: String
    var date = Date()
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var videoIDs: [UUID] = []
}

struct WatchRecord: Codable, Hashable {
    var videoID: UUID
    var position: Double
    var date: Date
}

struct AppNotification: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var body: String
    var date = Date()
    var read = false
}

// MARK: - Genealogy (database 1)

struct GenealogyPerson: Identifiable, Codable, Hashable {
    var id: String               // GEDCOM xref e.g. @I12@
    var givenName: String = ""
    var surname: String = ""
    var sex: String = ""
    var birthDate: String = ""
    var birthPlace: String = ""
    var deathDate: String = ""
    var deathPlace: String = ""
    var notes: String = ""
    var parentIDs: [String] = []
    var spouseIDs: [String] = []
    var childIDs: [String] = []

    var fullName: String {
        let n = "\(givenName) \(surname)".trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? id : n
    }
    var birthYear: Int? { GenealogyPerson.year(in: birthDate) }
    var isDeceased: Bool { !deathDate.isEmpty }
    /// Conservative: anyone without a death record born in the last 110 years (or unknown) is treated as possibly living.
    var possiblyLiving: Bool {
        if isDeceased { return false }
        guard let y = birthYear else { return true }
        return y > Calendar.current.component(.year, from: Date()) - 110
    }
    static func year(in s: String) -> Int? {
        let digits = s.split(whereSeparator: { !$0.isNumber })
        for d in digits where d.count == 4 { if let y = Int(d) { return y } }
        return nil
    }
}

// MARK: - Digital actors (database 2)

enum ActorOrigin: String, Codable, CaseIterable {
    case textDescription = "Text description"
    case synthetic = "Original synthetic actor"
    case photos = "Authorized photographs"
    case video = "Authorized video recording"
    case worldFamilyTree = "WorldFamilyTree record"
    case historical = "Historical description"
    case customCharacter = "Created from a custom character"
}

enum ReferenceKind: String, Codable, CaseIterable {
    case headshot = "Headshot", front = "Front", side = "Side", expression = "Expression", costume = "Costume", other = "Other"
}

struct ReferenceImage: Identifiable, Codable, Hashable {
    var id = UUID()
    var fileName: String
    var kind: ReferenceKind
    var approved: Bool = false
    var generated: Bool = false
    var note: String = ""
}

struct PermissionRecord: Codable, Hashable {
    var subjectIsLiving: Bool = false
    var likenessConsent: Bool = false
    var voiceConsent: Bool = false
    var performanceConsent: Bool = false
    var consentNote: String = ""
    var recordedAt: Date?
}

enum VoiceKind: String, Codable, CaseIterable {
    case none = "No voice assigned"
    case systemVoice = "Apple system voice (speech synthesis, NOT cloning)"
    case personalVoice = "Apple Personal Voice (user-authorized)"
    case clonedModel = "Reference-audio cloned voice"
}

struct VoiceSample: Identifiable, Codable, Hashable {
    var id = UUID()
    var fileName: String
    var duration: Double = 0
    var authorized: Bool = false
    var note: String = ""
    var recordedAt = Date()
}

struct VoiceDNA: Codable, Hashable {
    var kind: VoiceKind = .none
    var voiceIdentifier: String?
    var rate: Float = 0.5
    var pitch: Float = 1.0
    var accentNote: String = ""
    var samples: [VoiceSample] = []
    var pronunciations: [String: String] = [:]
}

enum EmotionCategory: String, Codable, CaseIterable, Identifiable {
    case conversation = "Normal conversation", happiness = "Happiness", sadness = "Sadness", anger = "Anger"
    case fear = "Fear", romance = "Romantic", comedy = "Comedy", action = "Action", whisper = "Whispering"
    case crying = "Crying", excitement = "Excitement", walking = "Walking"
    var id: String { rawValue }
}

struct PerformanceDescriptors: Codable, Hashable {
    var framesAnalyzed: Int
    var framesWithBody: Int
    var motionEnergy: Double
    var headMovement: Double
    var handMovement: Double
    var postureUpright: Double
    var tempo: Double
    var summary: String
}

struct PerformanceReference: Identifiable, Codable, Hashable {
    var id = UUID()
    var videoFileName: String
    var emotion: EmotionCategory
    var poseFileName: String?
    var descriptors: PerformanceDescriptors?
    var authorized: Bool = false
    var addedAt = Date()
}

struct PerformanceDNA: Codable, Hashable {
    var references: [PerformanceReference] = []
    var notes: String = ""
}

struct DigitalActor: Identifiable, Codable, Hashable {
    var id = UUID()
    var fullName: String
    var origin: ActorOrigin = .textDescription
    var genealogyID: String?
    var sourceCharacterID: UUID?
    var ageAppearance: String = ""
    var faceDescription: String = ""
    var hairDescription: String = ""
    var eyeDescription: String = ""
    var bodyDescription: String = ""
    var height: String = ""
    var references: [ReferenceImage] = []
    var voice = VoiceDNA()
    var performance = PerformanceDNA()
    var permissions = PermissionRecord()
    var productionHistory: [String] = []
    var isHistoricalInterpretation: Bool = false
    var approvedForCasting: Bool = false
    var identityLocked: Bool = false
    var createdAt = Date()

    var headshot: ReferenceImage? {
        references.first(where: { $0.kind == .headshot && $0.approved }) ?? references.first(where: { $0.kind == .headshot }) ?? references.first
    }
    var castingEligible: Bool {
        if !approvedForCasting { return false }
        if permissions.subjectIsLiving && !permissions.likenessConsent { return false }
        return true
    }
}

// MARK: - Fictional / custom characters (database 3)

enum CharacterSource: String, Codable, CaseIterable {
    case custom = "Custom character"
    case myStreetSlot = "MyStreet role"
    case originalUniverse = "Original expanded universe"
    case creatorPersona = "AI creator persona"
}

struct CharacterRelationship: Identifiable, Codable, Hashable {
    var id = UUID()
    var otherCharacterID: UUID
    var kind: String   // e.g. "Sister", "Best friend", "Rival", "Romantic interest"
}

struct FictionalCharacter: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var source: CharacterSource = .custom
    var archetype: String = ""
    var age: String = ""
    var pronouns: String = ""
    var personality: String = ""
    var appearance: String = ""
    var wardrobe: String = ""
    var abilities: String = ""
    var backstory: String = ""
    var goals: String = ""
    var catchphrases: String = ""
    var relationships: [CharacterRelationship] = []
    var actorID: UUID?
    var actorLocked: Bool = false
    var performanceActorID: UUID?      // borrow Performance DNA from another actor
    var universeID: String = "ZMF-OMNIVERSE"
    var canon: String = "Draft"
    var colorHex: String = "E11D2E"
    var portraitFileName: String?
    var createdAt = Date()
}

// MARK: - Locations

struct LocationEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var kind: String = "House"
    var architecture: String = ""
    var layout: String = ""
    var materials: String = ""
    var lighting: String = ""
    var palette: String = ""
    var referenceImages: [String] = []
    var characterIDs: [UUID] = []
    var history: [String] = []
    var locked: Bool = false
}

// MARK: - Productions

enum ProductionKind: String, Codable, CaseIterable {
    case myStreet = "MyStreet: Live Action"
    case original = "Original production"
    case creatorVideo = "AI creator video"
}

enum AdaptationMode: String, Codable, CaseIterable {
    case faithful = "Faithful Adaptation (requires rights)"
    case alternateUniverse = "Alternate Universe"
    case originalExpanded = "Original Expanded Universe"
}

enum AutomationLevel: String, Codable, CaseIterable {
    case manual = "Manual Director"
    case assisted = "Assisted Director"
    case autonomous = "Autonomous Studio"
}

enum ProductionStyle: String, Codable, CaseIterable {
    case yaDrama = "Young-adult TV drama", teen = "Teen drama", fantasy = "Fantasy drama", romcom = "Romantic comedy"
    case thriller = "Supernatural thriller", horror = "Horror", feature = "Cinematic feature", vlog = "Original vlog"
    case documentary = "Documentary", animation = "Animation (explicitly selected)"
}

enum AspectChoice: String, Codable, CaseIterable {
    case landscape = "16:9", portrait = "9:16", square = "1:1"
    var renderSize: CGSize {
        switch self {
        case .landscape: return CGSize(width: 1920, height: 1080)
        case .portrait: return CGSize(width: 1080, height: 1920)
        case .square: return CGSize(width: 1080, height: 1080)
        }
    }
}

struct CastSlot: Identifiable, Codable, Hashable {
    var id = UUID()
    var roleName: String
    var characterID: UUID?
    var actorID: UUID?
    var locked: Bool = false
}

struct DialogueLine: Identifiable, Codable, Hashable {
    var id = UUID()
    var characterID: UUID?
    var speaker: String
    var text: String
    var audioFileName: String?
    var audioDuration: Double = 0
}

enum ClipOrigin: String, Codable, CaseIterable {
    case none = "No footage yet", filmed = "Filmed", imported = "Imported", generated = "AI generated", composited = "Composited"
}

enum ShotStatus: String, Codable, CaseIterable {
    case planned = "Planned", needsFootage = "Needs footage", voiced = "Voiced", ready = "Ready", failed = "Failed", approved = "Approved"
}

struct Shot: Identifiable, Codable, Hashable {
    var id = UUID()
    var heading: String = ""
    var description: String = ""
    var camera: String = ""
    var characterIDs: [UUID] = []
    var locationID: UUID?
    var dialogue: [DialogueLine] = []
    var targetDuration: Double = 3
    var clipFileName: String?
    var clipOrigin: ClipOrigin = .none
    var trimStart: Double = 0
    var trimEnd: Double = 0
    var status: ShotStatus = .planned
    var notes: String = ""
    var reconstructionPlan: String = ""
}

struct Episode: Identifiable, Codable, Hashable {
    var id = UUID()
    var season: Int = 1
    var number: Int = 1
    var title: String
    var logline: String = ""
    var targetRuntimeMinutes: Double = 5
    var scriptSections: [String] = []
    var continuitySummary: String = ""
    var shots: [Shot] = []
    var exportedVideoID: UUID?
    var lastExportNote: String = ""
    var outline: [String]?            // one story beat per script section (book adaptations)

    var script: String { scriptSections.joined(separator: "\n\n") }
}

struct Production: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var kind: ProductionKind = .original
    var mode: AdaptationMode = .originalExpanded
    var style: ProductionStyle = .yaDrama
    var automation: AutomationLevel = .assisted
    var aspect: AspectChoice = .landscape
    var channelID: UUID?
    var sourceVideoID: UUID?
    var castSlots: [CastSlot] = []
    var episodes: [Episode] = []
    var memory: [String] = []
    var bible: String = ""
    var universeID: String = "ZMF-OMNIVERSE"
    var rightsConfirmed: Bool = false
    var createdAt = Date()
}

// MARK: - Analysis manifests

struct TranscriptSegment: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

struct ManifestShot: Identifiable, Codable, Hashable {
    var id = UUID()
    var sceneIndex: Int
    var shotIndex: Int
    var start: Double
    var end: Double
    var keyframeFileName: String?
    var faceCount: Int = 0
    var bodyCount: Int = 0
    var labels: [String] = []
    var brightness: Double = 0
    var motion: Double = 0
    var cameraNote: String = ""
    var dialogue: String = ""
    var confidence: Double = 0
    var needsReview: Bool = false
    var reconstruction: String = ""
    var roleTags: [RoleTag]?          // optional so v0.1.1 data still loads
}

struct SceneManifest: Identifiable, Codable, Hashable {
    var id = UUID()
    var videoID: UUID
    var createdAt = Date()
    var duration: Double = 0
    var shots: [ManifestShot] = []
    var transcript: [TranscriptSegment] = []
    var transcriptionNote: String = ""
    var productionID: UUID?           // the series this source belongs to (cast memory)
}

// MARK: - Jobs (CHRONOS)

enum JobKind: String, Codable, CaseIterable {
    case analyzeVideo = "Analyze source video"
    case extractPerformance = "Extract Performance DNA"
    case renderDialogue = "Render dialogue audio"
    case assembleEpisode = "Assemble & export episode"
    case generateVideo = "Generate neural video"
    case adaptBook = "Adapt book to screenplay"
    case benchmark = "Hardware benchmark"
}

enum JobState: String, Codable, CaseIterable {
    case queued = "Queued", running = "Running", paused = "Paused", waiting = "Waiting for safe conditions"
    case done = "Completed", failed = "Failed"
}

struct ProductionJob: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: JobKind
    var title: String
    var targetID: UUID?
    var secondaryID: UUID?
    var tertiaryID: UUID?
    var state: JobState = .queued
    var progress: Double = 0
    var message: String = ""
    var priority: Int = 1
    var attempts: Int = 0
    var createdAt = Date()
    var startedAt: Date?
    var finishedAt: Date?
    var deadline: Date?
}

// MARK: - Models, logs, settings

enum ModelCategory: String, Codable, CaseIterable {
    case language = "Language", vision = "Vision", transcription = "Transcription", image = "Image generation"
    case video = "Video generation", voice = "Voice", lipSync = "Lip sync", upscale = "Upscaling"
    case poseDepth = "Pose & depth", identity = "Character identity"
}

struct ModelEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var category: ModelCategory
    var version: String = ""
    var approxSize: String = ""
    var license: String = ""
    var capabilities: String = ""
    var runtime: String = ""
    var reference: String = ""
    var builtIn: Bool = false
    var localFileName: String?
    var sizeBytes: Int64 = 0
    var sha256: String = ""
    var status: ImplementationStatus = .missingModel
    var testNote: String = ""
    var benchmark: String = ""
}

struct NetworkLogEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var url: String
    var purpose: String
    var bytes: Int64 = 0
    var succeeded: Bool = false
}

enum ProductionModeSetting: String, Codable, CaseIterable {
    case batterySaver = "01 Battery Saver"
    case mobilePreview = "02 Mobile Preview"
    case balanced = "03 Balanced Production"
    case cinematic = "04 Cinematic Production"
    case overnight = "05 Overnight Studio"
}

struct AppSettings: Codable, Hashable {
    var onboarded = false
    var ownerName = "ZMF Studios"
    var faceIDLock = false
    var offlineMode = false
    var productionMode: ProductionModeSetting = .balanced
    var storageLimitGB: Double = 40
    var minBatteryPercent: Int = 20
    var overnightRequiresPower = true
    var notificationsEnabled = true
    var defaultAspect: AspectChoice = .landscape
    var jobAverages: [String: Double] = [:]
    var lastBenchmark: String = ""
}

struct MainDatabase: Codable {
    var videos: [VideoItem] = []
    var channels: [Channel] = []
    var subscriptions: [UUID] = []
    var comments: [Comment] = []
    var playlists: [Playlist] = []
    var history: [WatchRecord] = []
    var watchLater: [UUID] = []
    var notifications: [AppNotification] = []
    var locations: [LocationEntry] = []
    var productions: [Production] = []
    var manifests: [SceneManifest] = []
    var jobs: [ProductionJob] = []
    var models: [ModelEntry] = []
    var networkLog: [NetworkLogEntry] = []
    var settings = AppSettings()
}
