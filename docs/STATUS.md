# Capability Status — V0.1.0

Generated from `Packages/ZMFCore/Sources/ZMFCore/FeatureMatrix.swift` (the same list the app shows under Settings → Capability Status).

**No physical iPhone 16 Pro was available during development. Nothing below is device verified.**

| Area | Feature | Status | Notes |
|---|---|---|---|
| Core | Production database (Codable JSON, file-protected sandbox) | Implemented but device verification required | Unit-tested on macOS CI. |
| Core | Create production: 12 formats × 6 creation modes, ≤45 min runtime | Implemented but device verification required |  |
| Book Studio | PDF (PDFKit), EPUB, DOCX, TXT, Fountain, FDX, pasted text | Implemented but device verification required | EPUB/DOCX via built-in pure-Swift ZIP/DEFLATE reader. |
| Book Studio | Chapter-aware story bible + local search | Implemented but device verification required | Rule-based pass always; LLM chapter analysis when a model is installed. |
| Book Studio | Book → full screenplay (all acts) with 7 presets | Implemented but device verification required | Requires an installed MLX language model. |
| J.A.R.V.I.S. | On-device LLM (MLX Swift LM: Qwen3 0.6B/1.7B, Llama 3.2 1B/3B, Gemma 3 1B) | Implemented but device verification required | 4-bit models; one model shared by 25 departments; loaded on demand, unloaded before image/voice work. |
| J.A.R.V.I.S. | 25 departments, task queue, persistent chat + project memory | Implemented but device verification required |  |
| Screenplay Studio | Fountain editor, scene numbering, revisions, duration estimates, episodes | Implemented but device verification required |  |
| Screenplay Studio | Auto character/prop/location/schedule extraction on every edit | Implemented but device verification required | Mago alias rule; locked casting preserved. |
| Casting | Digital actor library, consent records, appearance controls | Implemented but device verification required |  |
| Casting | Automatic casting breakdown (7 categories) + lockable assignments | Implemented but device verification required |  |
| Voice | In-app recording, WAV/M4A/MP3/video import, silence removal, noise/clipping checks | Implemented but device verification required |  |
| Voice | Reference-conditioned voice cloning (MOSS-TTS-Nano-100M, Core ML, no transcript) | Experimental | Upstream reports Mac validation only; iPhone quality/speed not yet measured. |
| Voice | Emotion/speed/pitch/volume/whisper/shout controls | Experimental | Applied as post-processing to cloned audio; emotion is conveyed by text + delivery processing, not a model emotion token. |
| Voice | Standard system TTS fallback | Implemented but device verification required | AVSpeechSynthesizer — always labelled 'not cloning'. |
| Director | Automatic shot lists (IDs, coverage, camera, lighting, costumes, props, prompts) | Implemented but device verification required | Rule-based coverage grammar; LLM revisions per shot. |
| Storyboards | Local image generation (Core ML Stable Diffusion 2.1 base, 512×512) | Implemented but device verification required | Apple's ml-stable-diffusion pipeline, palettized split-einsum model for the Neural Engine. |
| Rendering | Backend B: image-to-motion (procedural camera moves, parallax, blink/mouth animation) | Implemented but device verification required | Procedural animation — labelled as such, never as generative video. |
| Rendering | Backend C: live-action transformation (person segmentation, background replacement, grading) | Implemented but device verification required | Vision VNGeneratePersonSegmentationRequest + Core Image. |
| Rendering | Backend D: local text/image-to-video generation | Unsupported on target hardware | No candidate verified to run within iPhone memory; see docs/VIDEO_MODEL_RESEARCH.md. |
| Rendering | Backend E: hybrid production assembly | Implemented but device verification required |  |
| Rendering | Render queue, checkpoints, crash recovery, thermal/battery/storage/memory governor | Implemented but device verification required |  |
| Lip-sync | Procedural viseme lip-sync from text + audio envelope | Experimental | Labelled procedural. No neural lip-sync model integrated. |
| Lip-sync | Neural lip-sync (Wav2Lip-class) | Not yet implemented | No iOS-verified model package available. |
| Live action | iPhone camera capture, mask, green screen, color match, digital character placement | Implemented but device verification required |  |
| Editing | Multitrack timeline, trims, speed, crop, grade, titles, subtitles, transitions, keyframes, undo/redo | Implemented but device verification required | AVFoundation composition. |
| Editing | Export 720p/1080p/4K · H.264/HEVC · MP4/MOV · 16:9/9:16/2.39 · 24/25/30/60 fps | Implemented but device verification required | Each combination checked with AVAssetExportSession compatibility before export. |
| Sound | Dialogue mix, normalization, noise gate, procedural score (8 moods), ambience, foley | Implemented but device verification required | All audio synthesized locally from original code. |
| Sound | Neural music generation | Not yet implemented | Not integrated in V0.1.0. |
| Autonomy | GREENLIGHT PRODUCTION 17-step pipeline with approval gates and pauses | Implemented but device verification required |  |
| Library | ZMF+ offline streaming library | Implemented but device verification required |  |
| Omniverse | Universes, phases, sagas, canon status, contradiction flags | Implemented but device verification required |  |
| Privacy | Offline runtime: network only for user-approved model downloads | Implemented but device verification required | No analytics, no cloud inference, no accounts. |
| Build | Unsigned IPA via GitHub Actions (macOS runner) | Implemented but device verification required | See docs/BUILD.md for the verified artifact status. |
