# WorldFamilyTree RTV Competition Network — V0.1.0

**Developer:** ZMF Hollywood Studios · **Founder:** Zachary Froelicher · **Executive Producer AI:** J.A.R.V.I.S.
**Season 1:** *WORLDFAMILYTREE BIG BROTHER — GENERATIONS*

WorldFamilyTree RTV is an autonomous reality-TV simulation in the style of a Big Brother US-type format. It runs on its own custom engine, the **ZMF Reality Engine**: native C++17, with no third-party game engine.

Simulated houseguests live in a 3D house and do the following on their own:
- talk with synthesized voices and lip-sync
- form alliances and play HOH and Power of Veto competitions
- nominate, vote and evict, then go to the jury, finale and reunion

Sixteen or more live cameras cover the house, and an automated director cuts between them. The program feed is encoded live to HLS for the **RTV+** iPhone companion app over your local network. Episodes are cut automatically from the recorded footage and exported as MP4 files.

Some houseguests can come from your own family tree (GEDCOM). These characters are always labelled as *fictional interpretations*. Simulated events are never written back into your genealogy.

> **Status:** this is a working vertical slice, not a finished AAA product. Read [STATUS.md](STATUS.md) for an exact list of what is done, what is partial and what is missing. It also says what was and was not tested, including that the Windows executable was cross-compiled but never run on Windows during development.

## Documents

| Document | Contents |
|---|---|
| [USER_MANUAL.md](USER_MANUAL.md) | Installing, first run, the 23 production apps, RTV+ pairing, time modes, episodes, family tree |
| [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Common problems and fixes |
| [STATUS.md](STATUS.md) | Honest feature status, acceptance results, known limitations |
| [SECURITY.md](SECURITY.md) | Network exposure, pairing, tokens, what the AI may and may not do |
| [PRIVACY.md](PRIVACY.md) | What data is stored, where, and what never leaves the computer |
| [LICENSES.md](LICENSES.md) | Third-party components and their licences |
| [CHANGELOG.md](CHANGELOG.md) | Version history |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Source layout and how the systems fit together |

## Quick start (Windows 10/11)

1. Unzip `WorldFamilyTree_RTV_Network_V0.1.0_Windows.zip` to a folder, for example `C:\WorldFamilyTreeRTV`.
2. **Optional, but needed for live streaming and MP4 episodes:** run `tools\install_dependencies.ps1`. It asks before downloading FFmpeg, and the optional local AI.
3. Start `WorldFamilyTreeRTV.exe`. On first start it:
   - imports the fictional demo family;
   - casts Season 1;
   - benchmarks your PC to pick Eco, Standard or Ultra quality;
   - opens the control room.
4. To watch on an iPhone, open **16 RTV+ Devices** and follow the steps there: Safari, then the address shown, then the 6-digit code.

A headless server, `zmf_rtv_server.exe`, is included for running without a window, for example on a spare PC.

## Building from source

Requirements:
- CMake 3.16 or newer
- A C++17 compiler: MSVC 2019+, MinGW-w64 GCC 12+, or GCC/Clang on Linux

```sh
# Windows (MSVC or MinGW) or Linux
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j

# Cross-compile the Windows build on Linux
cmake -S . -B build-win -DCMAKE_TOOLCHAIN_FILE=cmake/mingw-w64.cmake
cmake --build build-win -j

# Tests and end-to-end acceptance run (Linux/macOS shell, needs ffmpeg + curl)
./build/zmf_tests .
tools/acceptance.sh
```

`tools/package_windows.sh` builds the Windows distribution zip.
