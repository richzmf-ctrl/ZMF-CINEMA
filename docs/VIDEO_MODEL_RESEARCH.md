# Local video generation on iPhone — research notes (V0.1.0)

**Decision: Backend D is _Unsupported on target hardware_ in V0.1.0.**

Criteria for enabling a model:
1. It has a Core ML or MLX package that runs on iOS.
2. Its peak memory fits inside the roughly 6 GB the app can get on an 8 GB iPhone 16 Pro (with the increased-memory-limit entitlement).
3. It survives sustained thermal load.
4. Its license permits redistribution.

- Open text/image-to-video diffusion models (the 1–14B-parameter class) need far more memory than this in practice, and no iOS-verified package was found.
- Smaller research models had no maintained iOS runtime that could be audited.
- No benchmark was run, because no physical device was available. None is claimed.

Instead, the app uses:
- **B · Image-to-motion:** procedural camera moves, start/end-frame blending, viseme lip-sync and blinks over SD 2.1 frames. This is labelled procedural.
- **C · Live action:** the user's own footage, segmented and composited.

Re-evaluate when a vetted Core ML video model ships with published iPhone memory figures.
