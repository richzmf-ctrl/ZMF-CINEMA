# ZMF TUBE — AI Creator Network
**v0.1.0 — The Mobile Live-Action Revolution** · ZMF Studios · native iOS (Swift / SwiftUI) · iPhone 16 Pro (A18 Pro), iOS 18+

ZMF TUBE is a personal streaming network and on-device production studio. Everything runs on the iPhone. There is no cloud inference, no companion PC, no paid API and no telemetry.

> **Honesty first:** this build does **not** generate neural video, clone voices, generate AI headshots, or lip-sync. No model with a verified iPhone runtime fits those jobs yet. Those features show up in the app as **unavailable**, and the app never fakes them with photos, slideshows, or labels that pretend an asset was generated. See `docs/IMPLEMENTATION_STATUS.md`.

## Get the IPA from GitHub (no Mac needed)

1. Create an **empty** GitHub repository, for example `ZMF-TUBE`.
2. Upload the contents of this folder (keep the `.github/workflows` folder). On iPhone, the easiest way is the GitHub website: open the repo, choose **Add file → Upload files**, and upload the unzipped folders. Alternatively, ask Claude to push the code for you once the repo exists.
3. Pushing to `main` starts **Actions → "Build ZMFTube.ipa"**. You can also run it by hand from the Actions tab with **Run workflow**.
4. Download the result in one of two places:
   - **Releases**: `v0.1.0-buildN` → `ZMFTube.ipa`
   - **Actions run → Artifacts**: `ZMFTube-ipa`
5. Sign and install it with **Signulous**: upload `ZMFTube.ipa` to your Signulous dashboard and install it on your iPhone. Your own Apple Developer certificate also works.

The workflow builds an **unsigned** arm64 `.app` with Xcode on GitHub's macOS runner, packages it as a real `Payload/ZMFTube.app` IPA, and publishes a SHA-256 checksum next to it. The IPA must be signed before iOS will install it.

If a build fails, open the run and download the **xcodebuild-log** artifact. The `error:` lines in it show exactly what to fix.

## Recommended setup on the iPhone
- **iOS 26 with Apple Intelligence turned on** (Settings → Apple Intelligence & Siri). J.A.R.V.I.S. uses Apple's on-device foundation model. On iOS 18 the app still works, but JARVIS shows as unavailable.
- **Enhanced or Premium voices** (Settings → Accessibility → Spoken Content → Voices) make dialogue sound more natural.
- **Personal Voice** (Settings → Accessibility → Personal Voice) lets an actor use *your own* voice, with your authorization.

## Project layout
```
project.yml                  XcodeGen spec (the .xcodeproj is generated in CI)
.github/workflows/           GitHub Actions IPA build + release
ZMFTube/App                  App entry, tabs, onboarding
ZMFTube/Core                 Data model, storage, analysis, GEDCOM, JARVIS, voice,
                             Performance DNA, assembly/export, hardware, CHRONOS queue, models
ZMFTube/UI                   SwiftUI screens
ZMFTube/Resources            Asset catalog, privacy manifest
ZMFTubeTests                 Unit tests (GEDCOM, script→shots, release logic, catalog honesty)
docs/                        Status, hardware report, licenses, device test plan
```

## Building locally (if you ever have a Mac)
```
brew install xcodegen
xcodegen generate
open ZMFTube.xcodeproj
```
Set your Team under Signing & Capabilities, then run the app on a device.
