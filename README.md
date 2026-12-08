# ZMF Hollywood Studios — Mago Mobile Edition V0.1.0

An on-device AI film studio for iPhone (target: iPhone 16 Pro, iOS 18+). It is an iOS adaptation of
[Mago Studio](https://github.com/MagoStudio/MagoStudio) (AGPL-3.0-only).

Once you install models, everything runs **offline on the iPhone**:
- screenplay writing (MLX Swift LM)
- storyboard frames (Core ML Stable Diffusion 2.1)
- voice cloning (MOSS-TTS-Nano, Core ML)
- segmentation (Vision)
- assembly and export (AVFoundation)

There are no accounts, no API keys and no cloud inference.

> **Honest status.** This is a native SwiftUI app compiled in GitHub Actions. No physical iPhone was
> available during development, so **no feature is device verified**. See [docs/STATUS.md](docs/STATUS.md).
> Shots are rendered as stills generated at 512×512 and then animated procedurally (camera moves, facial
> animation and lip-sync), or as your own iPhone footage composited with AI elements. The app does **not**
> generate photorealistic live-action video. Local video generation (Backend D) is unsupported on iPhone in V0.1.0.

## Get the IPA
1. Open **Actions → Build unsigned IPA → Run workflow** (this works from a phone browser).
2. Download the `ZMF-Hollywood-Studios-Mago-Mobile-V0.1.0` artifact. It contains
   `ZMF-Hollywood-Studios-Mago-Mobile-V0.1.0.ipa` and its SHA-256.
3. The IPA is **unsigned** (ad-hoc entitlements only). Before installing it on an iPhone, sign it with your
   own Apple ID / developer certificate using a signing tool.

See [docs/BUILD.md](docs/BUILD.md) for details and the build-state ladder.

## Repository layout
| Path | Contents |
|---|---|
| `App/` | SwiftUI app: services (LLM, image generation, voice, render, assembly, queue) and views |
| `Packages/ZMFCore` | Foundation-only core: data model, Fountain/FDX parser, breakdowns, shot planner, ZIP/EPUB/DOCX, audio DSP, pipeline. Has unit tests. |
| `Packages/StableDiffusionKit` | Vendored apple/ml-stable-diffusion (MIT), with the SD3/T5 files removed |
| `Packages/MossTTSNanoKit` | Vendored MOSS-TTS-Nano module from soniqo/speech-swift (Apache-2.0) |
| `project.yml` | XcodeGen spec; CI generates the Xcode project from it |
| `.github/workflows/build-ipa.yml` | macOS build. It compiles code only and never touches productions or personal media. |
| `docs/` | Status, build, migration, model licenses, video research, acceptance test |
| `ZMF-Cinemas-0.2-Quest.apk` | Previous, unrelated Quest/Android client (kept unchanged) |

## License
GNU AGPL v3 only (see `LICENSE`). Third-party code and model licenses are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [docs/MODEL_LICENSES.md](docs/MODEL_LICENSES.md).
