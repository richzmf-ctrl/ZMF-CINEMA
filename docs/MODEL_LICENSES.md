# Model license audit

Models are never bundled in the IPA. The user installs them from their original repositories.

| Model | Source | License | Commercial use | Notes |
|---|---|---|---|---|
| Qwen3 1.7B / 0.6B (MLX 4-bit) | mlx-community | Apache-2.0 | Yes | Recommended J.A.R.V.I.S. core |
| Llama 3.2 3B / 1B Instruct (MLX 4-bit) | mlx-community | Llama 3.2 Community License | Yes, with conditions (acceptable use policy; 700M MAU clause) | |
| Gemma 3 1B IT (MLX 4-bit) | mlx-community | Gemma Terms of Use | Yes, with use restrictions | |
| Stable Diffusion 2.1 base (Core ML, palettized) | apple/coreml-stable-diffusion-2-1-base-palettized | CreativeML Open RAIL++-M | Yes, with use-based restrictions | |
| MOSS-TTS-Nano 100M (Core ML) | aufklarer/MOSS-TTS-Nano-100M-CoreML | Apache-2.0 (upstream OpenMOSS) | Yes | Voice cloning requires the speaker's consent (enforced in app) |
| iOS speech, Vision segmentation, face landmarks | Apple (built-in) | iOS SDK | — | |

Verify each license on its model card before distributing generated content. The licenses above were
recorded at development time and can change.
