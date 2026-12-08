# Mago Studio (desktop) → Mago Mobile Edition

| Mago desktop concept | Mobile implementation |
|---|---|
| Electron/React UI | SwiftUI (`App/Views`) |
| Python/Node backends, ComfyUI, cloud APIs | Removed. Replaced by on-device runtimes: MLX Swift LM, Core ML Stable Diffusion, Core ML MOSS-TTS-Nano, Vision, AVFoundation |
| Project → Shot → Track → Clip → Asset | `Production` → `Shot`/`ShotVersion` → `Timeline.Track` → `Clip` → files in the production folder (`ZMFCore/Models.swift`, `Pipeline.swift`) |
| Shot lock / pinned take | `Shot.locked`, `pinnedVersionID`, `addVersion` (keeps the pin on locked shots), `rollback` |
| Character alias rule | `CharacterExtractor.aliasesMatch` (same rule, unit-tested) |
| Local SQLite project DB | Codable JSON documents with iOS file protection (`StudioStore`) |
| Model provider settings / API keys | Model Center: local models only, no keys |
| FFmpeg export | AVMutableComposition + AVAssetExportSession, with a capability check |
| Background workers | `RenderQueue` (persisted) + BGProcessingTask + thermal/memory governor |
