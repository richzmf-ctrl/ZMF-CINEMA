# ZMF Hollywood Studios — Mago Mobile Edition V0.1.0

The first native iOS build, compiled by GitHub Actions. The IPA is **unsigned**: re-sign it before installing.
It has **not** been verified on a physical device.

## Highlights
- **Productions:** 12 formats, 6 creation modes, up to 45 minutes assembled per production.
- **Book Studio:** import PDF, EPUB, DOCX, TXT, Fountain or FDX. The app builds a chapter-aware story bible and adapts the whole book (7 presets).
- **J.A.R.V.I.S.:** one on-device LLM (Qwen3, Llama 3.2 or Gemma 3 via MLX) serving 25 departments.
- **Screenplay:** Fountain editor with revisions. Characters, props and locations are extracted automatically, and a schedule is built.
- **Casting:** digital actor library with consent records, casting lock, and one actor playing multiple roles.
- **Voice Studio:**
  - Voice cloning on device with MOSS-TTS-Nano. This is **experimental on iPhone**.
  - Standard iOS speech is clearly labelled as not cloning.
- **Storyboards:** Stable Diffusion 2.1 (Core ML) at 512×512, with img2img continuity.
- **Shots:** procedural camera motion, facial animation and lip-sync. These are labelled procedural.
- **Live-action studio:** Vision segmentation, background replacement, shadow and colour matching.
- **Editing:**
  - multitrack timeline with undo/redo
  - export at 720p, 1080p or 4K in H.264 or HEVC, as MP4 or MOV
  - 16:9, 9:16 or 2.39 aspect ratios at 24, 25, 30 or 60 fps
- **Sound:** procedural score (8 moods), ambience and foley.
- **GREENLIGHT PRODUCTION:** a 17-step autonomous pipeline with a persistent render queue and a thermal/memory governor.
- **Library and canon:** ZMF+ offline library and the ZMF Omniverse canon tracker.

## Known limitations
- No local video-generation model (Backend D is unsupported).
- No neural lip-sync and no neural music.
- 1080p/4K output is upscaled from 512×512 generation.
- See `docs/STATUS.md` for the full list.
