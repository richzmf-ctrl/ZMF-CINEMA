// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// The single source of truth for the in-app "Capability Status" screen and docs/STATUS.md.
// No physical iPhone 16 Pro was available to the developer, so nothing is "device verified".

import Foundation

public struct FeatureStatus: Identifiable, Hashable, Sendable {
    public var id: String { area + "/" + feature }
    public var area: String
    public var feature: String
    public var status: ImplementationStatus
    public var detail: String
}

public enum FeatureMatrix {
    static func f(_ a: String, _ n: String, _ s: ImplementationStatus, _ d: String) -> FeatureStatus { FeatureStatus(area: a, feature: n, status: s, detail: d) }

    public static let all: [FeatureStatus] = [
        f("Core", "Production database (Codable JSON, file-protected sandbox)", .needsDeviceVerification, "Unit-tested on macOS CI."),
        f("Core", "Create production: 12 formats × 6 creation modes, ≤45 min runtime", .needsDeviceVerification, ""),
        f("Book Studio", "PDF (PDFKit), EPUB, DOCX, TXT, Fountain, FDX, pasted text", .needsDeviceVerification, "EPUB/DOCX via built-in pure-Swift ZIP/DEFLATE reader."),
        f("Book Studio", "Chapter-aware story bible + local search", .needsDeviceVerification, "Rule-based pass always; LLM chapter analysis when a model is installed."),
        f("Book Studio", "Book → full screenplay (all acts) with 7 presets", .needsDeviceVerification, "Requires an installed MLX language model."),
        f("J.A.R.V.I.S.", "On-device LLM (MLX Swift LM: Qwen3 0.6B/1.7B, Llama 3.2 1B/3B, Gemma 3 1B)", .needsDeviceVerification, "4-bit models; one model shared by 25 departments; loaded on demand, unloaded before image/voice work."),
        f("J.A.R.V.I.S.", "25 departments, task queue, persistent chat + project memory", .needsDeviceVerification, ""),
        f("Screenplay Studio", "Fountain editor, scene numbering, revisions, duration estimates, episodes", .needsDeviceVerification, ""),
        f("Screenplay Studio", "Auto character/prop/location/schedule extraction on every edit", .needsDeviceVerification, "Mago alias rule; locked casting preserved."),
        f("Casting", "Digital actor library, consent records, appearance controls", .needsDeviceVerification, ""),
        f("Casting", "Automatic casting breakdown (7 categories) + lockable assignments", .needsDeviceVerification, ""),
        f("Voice", "In-app recording, WAV/M4A/MP3/video import, silence removal, noise/clipping checks", .needsDeviceVerification, ""),
        f("Voice", "Reference-conditioned voice cloning (MOSS-TTS-Nano-100M, Core ML, no transcript)", .experimental, "Upstream reports Mac validation only; iPhone quality/speed not yet measured."),
        f("Voice", "Emotion/speed/pitch/volume/whisper/shout controls", .experimental, "Applied as post-processing to cloned audio; emotion is conveyed by text + delivery processing, not a model emotion token."),
        f("Voice", "Standard system TTS fallback", .needsDeviceVerification, "AVSpeechSynthesizer — always labelled 'not cloning'."),
        f("Director", "Automatic shot lists (IDs, coverage, camera, lighting, costumes, props, prompts)", .needsDeviceVerification, "Rule-based coverage grammar; LLM revisions per shot."),
        f("Storyboards", "Local image generation (Core ML Stable Diffusion 2.1 base, 512×512)", .needsDeviceVerification, "Apple's ml-stable-diffusion pipeline, palettized split-einsum model for the Neural Engine."),
        f("Rendering", "Backend B: image-to-motion (procedural camera moves, parallax, blink/mouth animation)", .needsDeviceVerification, "Procedural animation — labelled as such, never as generative video."),
        f("Rendering", "Backend C: live-action transformation (person segmentation, background replacement, grading)", .needsDeviceVerification, "Vision VNGeneratePersonSegmentationRequest + Core Image."),
        f("Rendering", "Backend D: local text/image-to-video generation", .unsupported, "No candidate verified to run within iPhone memory; see docs/VIDEO_MODEL_RESEARCH.md."),
        f("Rendering", "Backend E: hybrid production assembly", .needsDeviceVerification, ""),
        f("Rendering", "Render queue, checkpoints, crash recovery, thermal/battery/storage/memory governor", .needsDeviceVerification, ""),
        f("Lip-sync", "Procedural viseme lip-sync from text + audio envelope", .experimental, "Labelled procedural. No neural lip-sync model integrated."),
        f("Lip-sync", "Neural lip-sync (Wav2Lip-class)", .notImplemented, "No iOS-verified model package available."),
        f("Live action", "iPhone camera capture, mask, green screen, color match, digital character placement", .needsDeviceVerification, ""),
        f("Editing", "Multitrack timeline, trims, speed, crop, grade, titles, subtitles, transitions, keyframes, undo/redo", .needsDeviceVerification, "AVFoundation composition."),
        f("Editing", "Export 720p/1080p/4K · H.264/HEVC · MP4/MOV · 16:9/9:16/2.39 · 24/25/30/60 fps", .needsDeviceVerification, "Each combination checked with AVAssetExportSession compatibility before export."),
        f("Sound", "Dialogue mix, normalization, noise gate, procedural score (8 moods), ambience, foley", .needsDeviceVerification, "All audio synthesized locally from original code."),
        f("Sound", "Neural music generation", .notImplemented, "Not integrated in V0.1.0."),
        f("Autonomy", "GREENLIGHT PRODUCTION 17-step pipeline with approval gates and pauses", .needsDeviceVerification, ""),
        f("Library", "ZMF+ offline streaming library", .needsDeviceVerification, ""),
        f("Omniverse", "Universes, phases, sagas, canon status, contradiction flags", .needsDeviceVerification, ""),
        f("Privacy", "Offline runtime: network only for user-approved model downloads", .needsDeviceVerification, "No analytics, no cloud inference, no accounts."),
        f("Build", "Unsigned IPA via GitHub Actions (macOS runner)", .needsDeviceVerification, "See docs/BUILD.md for the verified artifact status."),
    ]
}
