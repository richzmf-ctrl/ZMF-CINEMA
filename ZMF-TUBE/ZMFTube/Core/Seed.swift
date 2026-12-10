import Foundation

/// First-run content. Everything seeded here is text/data only — no media is presented as generated.
@MainActor
enum Seed {
    static let myStreetRoles = ["Aphmau", "Aaron", "Garroth", "Laurence", "Zane", "Kawaii~Chan",
                                "Katelyn", "Travis", "Dante", "Lucinda"]

    static func applyIfNeeded(_ store: AppStore) {
        if store.db.channels.isEmpty { seedChannels(store) }
        if !store.db.productions.contains(where: { $0.kind == .myStreet }) { seedMyStreet(store) }
        if store.db.models.isEmpty { store.db.models = modelCatalog() }
        if store.db.locations.isEmpty { seedLocations(store) }
    }

    private static func interests(_ pairs: [(ContentCategory, Double)]) -> [WeightedInterest] {
        pairs.map { WeightedInterest(category: $0.0, weight: $0.1) }
    }

    static func seedChannels(_ store: AppStore) {
        var owner = Channel(name: "ZMF Studios", handle: "@zmfstudios")
        owner.bio = "The home network of ZMF Studios productions — MyStreet: Live Action and original films."
        owner.isOwnerChannel = true
        owner.colorHex = "E11D2E"

        let pack: [(String, String, String, String, [(ContentCategory, Double)], String)] = [
            ("MasonPlays", "@masonplays", "Survival-challenge gamer who narrates every Minecraft run like a sports commentator.",
             "Competitive, upbeat, loyal to friends, hates losing a hardcore world.",
             [(.minecraft, 0.6), (.gaming, 0.25), (.lifestyle, 0.15)], "2F80ED"),
            ("OliverDaily", "@oliverdaily", "Daily vlogger chronicling fictional everyday adventures with his friend group.",
             "Warm, chatty, notices small details, always running slightly late.",
             [(.dailyVlogs, 0.6), (.lifestyle, 0.25), (.collaborations, 0.15)], "27AE60"),
            ("SiennaStories", "@siennastories", "Storyteller of young-adult romance and drama, writes original short films.",
             "Romantic, dramatic, empathetic, a little mysterious about her own life.",
             [(.storytime, 0.4), (.romance, 0.3), (.shortFilms, 0.3)], "EB5757"),
            ("KaiExplores", "@kaiexplores", "Virtual traveler exploring nature, cities and science along the way.",
             "Curious, calm, encyclopedic, loves maps.",
             [(.travel, 0.5), (.educational, 0.3), (.virtualIRL, 0.2)], "00B8A9"),
            ("AuroraAfterDark", "@auroraafterdark", "Horror host investigating fictional supernatural mysteries.",
             "Deadpan, brave on camera, secretly scared of the dark.",
             [(.horror, 0.6), (.storytime, 0.2), (.documentaries, 0.2)], "9B51E0"),
            ("AdrianUnfiltered", "@adrianunfiltered", "Podcast host with comedy, debates and creator interviews.",
             "Quick-witted, opinionated, generous with guests.",
             [(.podcasts, 0.6), (.comedy, 0.25), (.collaborations, 0.15)], "F2994A"),
            ("LunaCreates", "@lunacreates", "Artist and filmmaker sharing original productions and behind the scenes.",
             "Dreamy, perfectionist, encourages other creators.",
             [(.shortFilms, 0.4), (.behindTheScenes, 0.4), (.music, 0.2)], "56CCF2"),
            ("PixelLogan", "@pixellogan", "Tech tinkerer covering gadgets, games and creative experiments.",
             "Nerdy, enthusiastic, explains things clearly, terrible puns.",
             [(.technology, 0.5), (.gaming, 0.3), (.educational, 0.2)], "6FCF97"),
            ("EchoNights", "@echonights", "Night-time ASMR, relaxation, whispered roleplay and calm podcasts.",
             "Soft-spoken, patient, poetic.",
             [(.asmr, 0.6), (.fantasyRoleplay, 0.2), (.podcasts, 0.2)], "BB6BD9"),
            ("HunterAdventures", "@hunteradventures", "Original challenges, competitions and big collaboration events.",
             "Energetic, competitive, organizes everyone.",
             [(.challenges, 0.5), (.reality, 0.3), (.collaborations, 0.2)], "F2C94C")
        ]
        var channels = [owner]
        for p in pack {
            var c = Channel(name: p.0, handle: p.1)
            c.bio = p.2
            c.personality = p.3
            c.interests = interests(p.4)
            c.colorHex = p.5
            c.isAICreator = true
            c.isLaunchPack = true
            c.goals = ["Grow a loyal local audience", "Collaborate with other ZMF creators"]
            c.memory = ["Fictional creator persona created for the ZMF TUBE v0.1.0 launch pack. Not a real person."]
            channels.append(c)
        }
        store.db.channels = channels
        store.db.subscriptions = channels.map { $0.id }
    }

    static func seedMyStreet(_ store: AppStore) {
        var p = Production(title: "MyStreet: Live Action — WorldFamilyTree Edition")
        p.kind = .myStreet
        p.mode = .originalExpanded
        p.style = .yaDrama
        p.channelID = store.ownerChannel?.id
        p.castSlots = myStreetRoles.map { CastSlot(roleName: $0) }
        p.bible = "Photorealistic live-action young-adult suburban fantasy drama. Default mode is Original Expanded Universe until adaptation rights are confirmed."
        p.episodes = [Episode(season: 1, number: 1, title: "Pilot")]
        store.db.productions.insert(p, at: 0)
    }

    static func seedLocations(_ store: AppStore) {
        let base: [(String, String)] = [("Main Neighborhood Street", "Street"), ("Aphmau's House", "House"),
                                        ("Aphmau's Bedroom", "Bedroom"), ("Phoenix Drop High", "School"),
                                        ("Town Park", "Park"), ("Forest Edge", "Forest")]
        store.db.locations = base.map { LocationEntry(name: $0.0, kind: $0.1) }
    }

    static func modelCatalog() -> [ModelEntry] {
        func m(_ name: String, _ cat: ModelCategory, _ size: String, _ lic: String, _ caps: String, _ rt: String,
               _ ref: String, _ status: ImplementationStatus, _ note: String, builtIn: Bool = false) -> ModelEntry {
            var e = ModelEntry(name: name, category: cat)
            e.approxSize = size; e.license = lic; e.capabilities = caps; e.runtime = rt; e.reference = ref
            e.status = status; e.testNote = note; e.builtIn = builtIn
            return e
        }
        return [
            m("Apple Foundation Model (on-device)", .language, "Built into iOS 26", "Apple platform terms",
              "JARVIS chat, screenwriting, planning (~4K token context)", "FoundationModels framework",
              "developer.apple.com/documentation/foundationmodels", .implementedNotDeviceTested,
              "Used by JARVIS when Apple Intelligence is enabled. Availability is checked live.", builtIn: true),
            m("Apple Speech (on-device)", .transcription, "Built into iOS", "Apple platform terms",
              "Dialogue transcription with timestamps", "Speech framework (requiresOnDeviceRecognition)",
              "developer.apple.com/documentation/speech", .implementedNotDeviceTested, "Refuses to run if on-device recognition is unavailable — never falls back to Apple servers.", builtIn: true),
            m("Apple Vision", .vision, "Built into iOS", "Apple platform terms",
              "Faces, human body pose, scene classification", "Vision framework", "developer.apple.com/documentation/vision",
              .implementedNotDeviceTested, "Used for scene manifests and Performance DNA extraction.", builtIn: true),
            m("Apple speech synthesis + Personal Voice", .voice, "Built into iOS", "Apple platform terms",
              "Text-to-speech; Personal Voice only with user authorization. NOT reference-audio cloning.", "AVSpeechSynthesizer",
              "developer.apple.com/documentation/avfaudio/avspeechsynthesizer", .implementedNotDeviceTested, "Labeled as system speech, never as cloning.", builtIn: true),
            m("Qwen2.5 0.5B / 1.5B Instruct (GGUF)", .language, "≈0.4–1.1 GB (Q4)", "Apache-2.0", "Local LLM", "llama.cpp (not bundled in v0.1.0)",
              "huggingface.co/Qwen", .missingModel, "Runtime not integrated yet; weights can be stored but not executed."),
            m("Gemma 3 1B (GGUF)", .language, "≈0.8 GB (Q4)", "Gemma Terms of Use", "Local LLM", "llama.cpp (not bundled)",
              "huggingface.co/google", .missingModel, "Runtime not integrated yet."),
            m("Llama 3.2 1B Instruct (GGUF)", .language, "≈0.8 GB (Q4)", "Llama 3.2 Community License", "Local LLM", "llama.cpp (not bundled)",
              "huggingface.co/meta-llama", .missingModel, "Runtime not integrated yet."),
            m("SmolLM2 1.7B Instruct", .language, "≈1.0 GB (Q4)", "Apache-2.0", "Local LLM", "llama.cpp / MLX (not bundled)",
              "huggingface.co/HuggingFaceTB", .missingModel, "Runtime not integrated yet."),
            m("whisper.cpp base / small", .transcription, "≈150–500 MB", "MIT", "Multilingual transcription", "whisper.cpp (not bundled)",
              "github.com/ggml-org/whisper.cpp", .missingModel, "Apple Speech is used instead in v0.1.0."),
            m("Wan 2.1 T2V 1.3B", .video, "≈8 GB fp16 (more with T5 encoder)", "Apache-2.0", "Text/image-to-video",
              "No verified iOS runtime", "huggingface.co/Wan-AI", .hardwareIncompatible,
              "Reference requirement ≈8 GB VRAM plus a multi-GB text encoder; exceeds the per-app memory budget of an 8 GB iPhone without an unverified quantized mobile port."),
            m("LTX-Video (2B)", .video, "≈6+ GB", "LTX-Video open weights license", "Text/image-to-video", "No verified iOS runtime",
              "huggingface.co/Lightricks", .missingModel, "No Core ML / Metal mobile port verified."),
            m("stable-diffusion.cpp (video)", .video, "varies", "MIT (runtime)", "Wan support exists on desktop", "Not bundled",
              "github.com/leejet/stable-diffusion.cpp", .missingModel, "Not compiled for iOS in this build."),
            m("Apple ml-stable-diffusion (Core ML)", .image, "≈1.5–2.5 GB", "Model-specific (e.g. CreativeML OpenRAIL-M)",
              "Text-to-image headshots", "Core ML (compiled .mlmodelc resources)", "github.com/apple/ml-stable-diffusion", .missingModel,
              "Pipeline package not linked in v0.1.0; .mlmodel files can be load-tested in Model Manager."),
            m("Kokoro-82M", .voice, "≈330 MB", "Apache-2.0", "High-quality TTS (no cloning)", "ONNX / Core ML port needed",
              "huggingface.co/hexgrad/Kokoro-82M", .missingModel, "Runtime not integrated."),
            m("Chatterbox", .voice, "≈2 GB", "MIT", "Reference-audio voice cloning", "No verified iOS runtime",
              "github.com/resemble-ai/chatterbox", .missingModel, "Genuine cloning unavailable until a mobile port is verified."),
            m("OpenVoice V2", .voice, "≈0.5 GB", "MIT", "Tone-color voice cloning", "No verified iOS runtime",
              "github.com/myshell-ai/OpenVoice", .missingModel, "Runtime not integrated."),
            m("Piper voices", .voice, "≈60 MB each", "MIT runtime; per-voice licenses", "Fast TTS (no cloning)", "ONNX Runtime (not bundled)",
              "github.com/rhasspy/piper", .missingModel, "Runtime not integrated."),
            m("Depth Anything V2 Small", .poseDepth, "≈100 MB", "Apache-2.0", "Monocular depth", "Core ML conversion available from Apple",
              "huggingface.co/apple", .missingModel, "Import a .mlmodel / .mlpackage to load-test it."),
            m("Real-ESRGAN", .upscale, "≈65 MB", "BSD-3-Clause", "Super-resolution upscaling", "Core ML conversion needed",
              "github.com/xinntao/Real-ESRGAN", .missingModel, "Not integrated."),
            m("Wav2Lip / LatentSync", .lipSync, "varies", "Research / restricted licenses — verify", "Lip synchronization", "No verified iOS runtime",
              "—", .missingModel, "Lip sync unavailable in v0.1.0.")
        ]
    }
}
