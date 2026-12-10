# ZMF TUBE v0.2.0 — Implementation Status

Legend: **Implemented — not device-tested** means the code is written against Apple frameworks and builds in CI, but nobody has yet run it on a physical iPhone 16 Pro. No feature is marked "tested on physical iPhone", because no device testing was possible while it was developed.

| Area | Feature | Status | Notes |
|---|---|---|---|
| Streaming | Home, Discover/Search, Shorts, Subscriptions, Library, Player, Channels | Implemented — not device-tested | AVKit playback of local files; recommendations are ranked locally from watch history |
| Streaming | Playlists, history, continue watching, watch later, likes, local comments, notifications | Implemented — not device-tested | No fake viewers or subscribers; only local play counts |
| Import | Photos, Files, camera filming, provenance and rights records | Implemented — not device-tested | Originals are copied, never modified. MKV/WebM/AVI are stored but play only if AVFoundation can decode them |
| Import | YouTube URLs | Implemented — not device-tested | Saved as reference links only. No downloading, no DRM bypass |
| JARVIS | On-device LLM, 15 departments, per-production memory | Implemented — not device-tested | Apple Foundation Models (iOS 26 + Apple Intelligence). One shared model; departments are separate instructions |
| JARVIS | Qwen/Gemma/Llama/Phi/SmolLM via llama.cpp or MLX | Missing compatible model | Runtime not bundled in v0.1.0; weights can be stored in Model Manager |
| Understanding | Shot detection, faces, body poses, scene labels, brightness, camera-motion heuristic | Implemented — not device-tested | Frames are sampled sequentially at 160 px; the whole video is never loaded into memory |
| Understanding | Dialogue transcription | Implemented — not device-tested | Apple Speech with `requiresOnDeviceRecognition`; refuses to fall back to a server |
| Understanding | Speaker identification, emotion inference, weather | Incomplete | |
| Understanding | **Series cast memory**: tag characters on shots, find them in later episodes (works on game characters) | Implemented — not device-tested | Vision feature print + colour signature of the tagged region. Suggestions need your confirmation; thresholds untuned on device |
| Script | **PDF / EPUB / text import → season or feature screenplay** | Implemented — not device-tested | Needs JARVIS. Checkpointed CHRONOS job. No OCR for scanned PDFs; DRM EPUBs refused |
| Identity | GEDCOM import, casting browser, 3 separate databases | Implemented — not device-tested | genealogy.json, actors.json and characters.json are separate files |
| Identity | **Custom Characters (no WorldFamilyTree needed)** | Implemented — not device-tested | Create from templates, fictional relationships, casting, locks, "create actor from character", borrowed Performance DNA |
| Identity | Digital Actor Studio, Actor Reference Vault, permission records | Implemented — not device-tested | Living-person actors can't be cast until likeness consent is recorded |
| Identity | AI headshot generation | Missing compatible model | |
| Performance DNA | Pose-sequence extraction and descriptors from reference video | Implemented — not device-tested | Vision body pose. This is extraction, not training |
| Performance DNA | On-device fine-tuning / LoRA | Missing compatible model | |
| Voice | System voices and Personal Voice rendered to files | Implemented — not device-tested | Labeled as synthesis, never as cloning |
| Voice | Authorized sample recording and import, pronunciation dictionary | Implemented — not device-tested | |
| Voice | Reference-audio cloning (Chatterbox, OpenVoice) | Missing compatible model | |
| Voice | Speaker separation, cleanup, ADR | Incomplete | |
| Video | Neural text/image/video-to-video (Wan, LTX, VACE…) | Missing compatible model / hardware incompatible | Generate buttons stay disabled. The `generateVideo` job fails honestly |
| Video | Lip sync, identity-drift checks on generated clips | Missing compatible model | These depend on video generation |
| Reality Remake | Scene manifest, per-shot reconstruction plans (JARVIS), manifest → episode shot list | Implemented — not device-tested | Source dialogue is copied into an episode only when you confirm adaptation rights |
| Script | Section-by-section screenplay writing with continuity summaries; manual paste | Implemented — not device-tested | |
| Script | Screenplay → shot list parser | Implemented — not device-tested | Unit tested |
| Editing | Episode assembly, dialogue track, source-audio ducking, music bed, MP4 export, SRT | Implemented — not device-tested | AVFoundation |
| Editing | Timeline editor: trim, split, reorder, keep/drop audio, music | Implemented — not device-tested | Non-destructive edit list |
| Editing | Transitions, colour correction, burned-in subtitles | Incomplete | |
| CHRONOS | Persistent queue, priorities, pause/resume/retry, recovery after termination | Implemented — not device-tested | |
| CHRONOS | Thermal, battery, storage and power guards; five production modes; deadline feasibility | Implemented — not device-tested | Uses measured job averages |
| CHRONOS | BGProcessingTask background work; Studio Mode keeps screen awake | Implemented — not device-tested | iOS decides when background time is granted. Force-quit stops it |
| CHRONOS | BGContinuedProcessingTask / background GPU | Restricted by iOS | Needs an entitlement; not used |
| CHRONOS | Live Activities | Incomplete | Needs a widget extension |
| Creators | 10-creator launch pack, Creator Studio, weighted interests, friendships, JARVIS idea brainstorming, idea → production | Implemented — not device-tested | Portraits and banners are placeholder avatars, labeled as not generated |
| Creators | Autonomous creator uploads | Missing compatible model | Blocked by video generation; the app never schedules a fake completed video |
| Release | Private/scheduled/published, premieres, release calendar, episode collections | Implemented — not device-tested | |
| Release | External YouTube publishing | Incomplete | Use the Share Sheet |
| Models | Catalog, https download, SHA-256 verify, Files import, Core ML compile+load test | Implemented — not device-tested | Weights are data only; GGUF/safetensors are never marked compatible |
| Privacy | Face ID lock, file protection, internet activity log, backup export, full deletion | Implemented — not device-tested | |
| Hardware | Memory, thermal, battery, storage and GPU detection; MPS GPU and Accelerate CPU benchmark | Implemented — not device-tested | Neural Engine can't be queried directly |
| Platform | RealityKit location previews | Incomplete | |

## v0.2.0 — Lifesteal SMP

| Feature | Status | Notes |
|---|---|---|
| On-phone Bedrock-format server world, 10 client-less AI players, Lifesteal rules | Implemented — not device-tested | Go engine tested with `go test` on Linux; compiled for iOS in CI |
| AI minds (personality, memory, goals, allies, rivals, chat) | Implemented — not device-tested | Apple on-device model, one request at a time; instinct rules as fallback |
| Admin-only live POV stream | Experimental | SceneKit, flat-coloured blocks |
| Up to 6 POV recordings to .mp4 | Experimental | Offscreen SceneKit + AVAssetWriter, target 12 fps, measured fps shown |
| Publish recordings to ZMF TUBE | Implemented — not device-tested | Private first; publish or edit |
| Background play | Restricted by iOS | Saved and stopped on background, resumed on return |
| Voices, auto-editing, schedules, 30-creator scale, non-Apple local LLM | Incomplete | Not implemented |
