# Licence inventory

## Original work

Everything not listed below is original work by ZMF Hollywood Studios for WorldFamilyTree RTV. This covers:
- the ZMF Reality Engine;
- the simulation, AI, dialogue grammar and competition logic;
- the house layout (`data/houses/generations_house.json`);
- the procedural music generator and the formant speech synthesizer;
- the RTV+ web app, the icons, and the fictional demo family (`data/sample/demo_family.ged`).

No third-party game engine is used.

The house layout is an original design. It is *inspired by* the general room types of US reality-competition houses (diary room, HOH suite, backyard and so on) and does not copy any production's floor plan, logos, music or branding.

## Bundled third-party components

| Component | Version | Licence | Use |
|---|---|---|---|
| SQLite | 3.x amalgamation (`third_party/sqlite`) | Public domain | Network database |
| DejaVu Sans Mono glyphs | baked into `engine/render/FontData.h` by `tools/bake_font.py` | Bitstream Vera Fonts licence + DejaVu changes (public domain); permits embedding and redistribution | UI and on-screen graphics text |
| MinGW-w64 runtime (static) | GCC 13 toolchain | GCC Runtime Library Exception / MinGW-w64 public-domain + ZPL headers | Windows C/C++ runtime linked into the executables |

## Optional components downloaded by the user (not bundled)

`tools/install_dependencies.ps1` downloads these only with your approval.

| Component | Licence | Notes |
|---|---|---|
| FFmpeg (Windows build) | LGPL-2.1+ or GPL-3 depending on the build (the suggested "essentials" build is GPL with libx264) | Run as a separate program (`ffmpeg.exe`); not linked. Distributing a GPL FFmpeg build together with this software triggers the GPL's source-offer obligations for FFmpeg; the release zip therefore does **not** include it. |
| llama.cpp (`llama-server`) | MIT | Optional local dialogue model server, run as a separate program on 127.0.0.1. |
| GGUF language model | Licence of the chosen model (for example Apache-2.0 for Qwen2.5 Instruct, the Llama licence for Llama models) | You choose and accept the model licence when downloading. |

## Platform APIs

Windows system libraries are used through their public APIs and are not redistributed:
- Direct3D 11, DXGI and the D3D shader compiler
- WinMM (waveOut)
- Winsock
- GDI and User32
