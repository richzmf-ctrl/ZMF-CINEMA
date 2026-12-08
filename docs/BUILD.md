# Building V0.1.0

## Build-state ladder
These are separate states. The app only claims a state once there is evidence for it.

| State | Meaning | Evidence |
|---|---|---|
| Source generated | Swift sources + XcodeGen spec exist in the repo | this repository |
| Compilation successful | `xcodebuild archive` succeeds on the macOS runner | Actions run log |
| Unsigned IPA produced | `Payload/ZMFMagoMobile.app` zipped as `.ipa`, uploaded as an artifact | Actions artifact + `.sha256` |
| Signed | Re-signed with a user's certificate | done by the user, outside this repo |
| Installed | Running on an iPhone | user |
| Device verified | Features exercised on an iPhone 16 Pro per `ACCEPTANCE_TEST.md` | not done |

### Recorded state (branch `claude/jolly-dirac-bwoo12`, Actions run 48078045020)
- ✅ Source generated
- ✅ Compilation successful: `** ARCHIVE SUCCEEDED **` for `generic/platform=iOS` (arm64).
- ✅ Unsigned IPA produced and uploaded as an artifact:
  - file: `ZMF-Hollywood-Studios-Mago-Mobile-V0.1.0.ipa`, 7,983,359 bytes
  - SHA-256: `26e286513d6f2b010601aa68977b327b9991da467b217fbc96d6ade2505c1d5c`
  - CI verified:
    - the ad-hoc seal
    - the embedded `increased-memory-limit` entitlement
    - bundle id `com.zmfhollywood.ZMFMagoMobile`, version 0.1.0, minimum iOS 18.0
    - the MLX `default.metallib` is present
- ✅ ZMFCore unit tests pass on macOS (`swift test`).
- ✅ App smoke tests pass on an iPhone Pro iOS Simulator. The app launched as the test host. No AI models were exercised.
- ❌ Not signed for distribution. ❌ Not installed on a device. ❌ Not device verified.

Each new push rebuilds the IPA, so the size and hash change from run to run.

## CI pipeline (`.github/workflows/build-ipa.yml`)
1. `core-tests` runs `swift test` for `Packages/ZMFCore` on macOS.
2. `ipa`:
   1. Selects the newest Xcode and downloads the Metal toolchain (MLX compiles Metal shaders).
   2. `xcodegen generate`
   3. Resolves SwiftPM packages:
      - mlx-swift-lm 3.31.4
      - swift-transformers ≥ 1.3
      - the local packages
   4. `xcodebuild archive` with `CODE_SIGNING_ALLOWED=NO`
   5. Applies an ad-hoc `codesign` that embeds `com.apple.developer.kernel.increased-memory-limit`. Your re-signing tool must keep this entitlement, or iOS will cap memory too low for the LLM and diffusion models.
   6. Zips `Payload/` into `ZMF-Hollywood-Studios-Mago-Mobile-V0.1.0.ipa` and computes its SHA-256.

The runner compiles code only. Model weights, scripts, recordings and productions never exist in the
repository or the CI environment.

## Local build (Mac)
```sh
brew install xcodegen
xcodegen generate
open ZMFMagoMobile.xcodeproj   # set your team, run on an iPhone 15 Pro / 16 Pro (8 GB)
```

## Installing the unsigned IPA
Re-sign the IPA with your Apple ID, using a free or paid developer account and a signing tool of your choice.
Free accounts expire apps after 7 days. The *Increased Memory Limit* capability requires the entitlement to
be allowed for your App ID.
