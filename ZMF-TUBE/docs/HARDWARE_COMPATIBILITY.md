# Hardware Compatibility Report — iPhone 16 Pro (A18 Pro)

**Status: unverified.** No physical device was available while this was developed. Run the in-app benchmark (Create → Hardware & benchmark) to get real numbers.

## Known platform facts
- 8 GB of physical RAM. iOS gives each app only part of it. The app reads the live budget with `os_proc_available_memory()` and never assumes the full 8 GB.
- GPU: 6-core Apple GPU, Metal Apple9 family. The Neural Engine is reachable only through Core ML.
- iOS throttles under thermal pressure. CHRONOS pauses heavy work when the thermal state is *serious* and all work when it is *critical*.

## Why neural video generation is off in v0.1.0
| Model | Rough requirement | Verdict |
|---|---|---|
| Wan 2.1 T2V 1.3B | ~8 GB VRAM at reference settings, plus a multi-GB UMT5 text encoder | Exceeds the per-app memory budget without a quantized, mobile-ported runtime. None is verified on iOS |
| LTX-Video 2B | Several GB of fp16 weights plus a T5 encoder | No verified Core ML or Metal mobile port |
| stable-diffusion.cpp (Wan) | Desktop-oriented | Not compiled or verified for iOS in this build |

The architecture is ready for a model to be added in a future update: a persistent shot queue, per-shot checkpoints, pose sequences, and identity reference vaults. A model will only be enabled after it generates and exports a real moving clip on the device.

## What the benchmark measures
- GPU: 8× 2048×2048 fp32 matrix multiplies with MetalPerformanceShaders, timed with GPU timestamps.
- CPU: 512×512 `vDSP_mmul` matrix multiplies with Accelerate.
- The thermal state and the memory available to the app after the run.
