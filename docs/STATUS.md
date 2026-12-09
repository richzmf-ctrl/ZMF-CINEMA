# V0.1.0 status — what works, what is partial, what is missing

This page is deliberately blunt. V0.1.0 is a **working vertical slice**: the whole chain runs end to end on a real computer.

```
autonomous houseguests -> live cameras -> live stream -> recorded footage -> automatic MP4 episodes -> iPhone app
```

It is **not** a finished AAA product. Nothing below that is marked "partial" or "missing" should be read as finished.

## How it was verified

All checks ran in a Linux build environment (4-core x86-64 container, no GPU, no display, no audio device):

- **Automated tests** (`build/zmf_tests`): 19 tests, all passing. They cover:
  - JSON, RNG and SHA-256;
  - GEDCOM import, labels and round-trip, plus a check that exports contain no show data;
  - VoiceDNA 100/80/60/40/20/independent inheritance and anchor versioning;
  - casting (living people only with approval; unique first names);
  - house reachability, speech synthesis, music and the database (checkpoints, tokens, one vote per device);
  - conversation generation, no-omniscience, determinism and checkpoint save/load;
  - a **full 12-houseguest season** with rule invariants. The full season also passed with 7 different seeds.
- **End-to-end acceptance run** (`tools/acceptance.sh`): 20 of 20 checks passed. See [ACCEPTANCE_REPORT.md](ACCEPTANCE_REPORT.md). The run:
  1. starts the real server;
  2. pairs a device (wrong code rejected, code single-use);
  3. confirms unauthenticated API and HLS requests are refused;
  4. fetches a live HLS segment (H.264 1280×720 + AAC);
  5. produces an episode, downloads the MP4 (video, audio and subtitle tracks) with HTTP range support;
  6. `kill -9`s the server and confirms recovery from the checkpoint;
  7. shuts down cleanly in under 1 s;
  8. renders all 23 control-room apps.
- **Soak run:** see "Stability" below.

**Not verified:**
- **The Windows executables were cross-compiled with MinGW-w64 but never executed.** Wine crashes on startup inside this build container, and no Windows machine was available. The D3D11 presenter, waveOut audio, window input and the Windows code paths in the platform layer (process spawning, pipes, sockets, paths) are therefore **untested**. The shared code (simulation, rendering, streaming, episodes, database, UI) is the same code that was tested on Linux.
- No test on the target hardware (i7 + GT 1030), on an actual iPhone, or with a real language model. The LLM client was tested against a mock `llama-server` that echoed prompts; rewritten lines reached the transcript.
- No 24/7 run. **Reliable 24/7 operation is not claimed.**

## Feature status

| Area | Status | Notes |
|---|---|---|
| Custom engine, no third-party game engine | Done | ZMF Reality Engine, about 14k lines of C++17. |
| Direct3D 11 | Partial | D3D11 is used to **present** frames in the Windows window (GDI fallback). 3D rasterization runs on the **CPU** (multi-threaded software rasterizer) for the window, all cameras, the stream and episodes. A GPU 3D renderer is future work. |
| Visual quality | Partial | Clean low-poly look: articulated avatars with clothing colours, hair, expressions and lip-sync; furnished rooms; lights; day/night. Far from AAA. |
| Eco / Standard / Ultra + automatic benchmark | Done | Ultra is 1280×720 @ 20 fps (render about 45–56 ms/frame on 4 cores; it holds 20 fps because rendering is pipelined with encoding). Eco is 640×360 @ 12 fps for weaker CPUs. |
| GT 1030 / i7 target | Untested | Because rendering is CPU-based, the GPU is not the bottleneck. Expect Standard or Ultra on a 4+ core i7. |
| Autonomous houseguests (20 traits, needs, memories, no omniscience) | Done | Knowledge only from witnessing, hearing or being told; verified by tests. |
| Spontaneous conversations | Done | Dialogue acts are chosen per character from personality, relationships and knowledge. Wording comes from a large template grammar with anti-repetition. Optionally a local LLM rephrases lines (marked in the transcript). **Wording is template-based by default**, but who talks, about what, and what is said or promised are decided live by the AI. Nothing is a pre-written conversation. |
| Synthesized speech + lip sync | Done (basic quality) | Local formant synthesizer, per-character VoiceDNA. Sounds robotic. Neural TTS (for example Piper) is future work. |
| Lapel mics, per-mic channels, mixing desk | Done | Volume, mute, solo per mic; room, program or mute monitoring. |
| 16+ live cameras, honestly labelled | Done | 19 cameras plus an automated director. Every frame is rendered live. The badge always shows LIVE, ACCELERATED ×N or PAUSED. |
| Time modes | Done | Reality, Accelerated (×5 to ×300, auto-slows for events), Broadcast, Pause. |
| Checkpoints + crash recovery | Done | Every 30 s and at phase changes; last 12 kept. On restart, the offline period is acknowledged and not filled with invented footage. |
| HOH / Veto competitions computed from attributes | Done (simplified) | 7 competition types (endurance, balance, obstacle, trivia from real events, target toss, puzzle, luck). Visuals are simple. Players are moved to their stations at the start. |
| Nominations, veto meeting, live eviction, tie-break, jury, finale, reunion | Done | Full season verified by tests. |
| Twists | Done (3) | Double eviction, secret room, hidden immunity. |
| Automatic episodes to MP4 | Done | Cut from DVR footage with subtitles, narration, original music, credits and thumbnail. Unrecorded moments become labelled reconstruction cards. Quality of editing is basic. |
| Release schedule | Partial | Episodes are cut at weekly broadcast boundaries; manual approval option. No calendar-time scheduling. |
| RTV+ iPhone app (Safari PWA, HLS, pairing) | Done, untested on device | Standards-based (H.264 Main + AAC in HLS, PWA manifest). Verified with ffprobe and HTTP tests, not on a physical iPhone. |
| RTV+ security | Done | LAN/VPN-only addresses, single-use pairing codes with lockout, hashed tokens, revocation, token required for every media route. **No HTTPS yet** (LAN HTTP). |
| Real fan votes; no simulated audience | Done | One vote per paired device per season. No simulated audience figures anywhere. |
| GEDCOM import/export, genealogy separated from fiction | Done | Permanent IDs, confidence and branch labels, living-person approval gate, labelled characters. |
| VoiceDNA 5-generation inheritance + recursive anchors | Done | 100/80/60/40/20 % by generation; independent anchors at generation 5; versioned history. Recording-based anchors accept WAV analysis, but there is no recording UI. |
| 23 production apps | Done (simple) | All 23 apps exist and every control performs a real action. The apps are compact tools, not full professional suites. |
| Network history, careers, Hall of Fame, storage manager | Done | Next season is cast automatically, with returning players. |
| Local JARVIS AI via llama.cpp / GGUF | Partial | Optional dialogue rephrasing through a loopback `llama-server`. Other J.A.R.V.I.S. departments (director, editor, casting, competitions) are deterministic code, not language models. |
| House / theme designer app | Missing | The house is an editable JSON file (`data/houses/generations_house.json`), validated at load. There is no visual editor. |
| Realistic likeness / voice cloning of real people | Not included | Intentionally not implemented in V0.1.0. Consent fields exist in the genealogy record. |
| Automatic updates | Not included (by design) | No self-updating. Dependencies are installed only by the approval-gated script. |

## Stability

| Run | Result |
|---|---|
| Full-season headless simulation (12 houseguests, about 40 sim days) | Completes in about 20 s per seed; 7 seeds passed |
| Live server with streaming, accelerated ×60 | Acceptance run (about 4 min) passed, including `kill -9` recovery |
| Soak: live server with streaming + DVR, accelerated ×120 | See the soak table appended below |

## Known issues

- Ultra mode on a 4-core CPU uses about 50–60 % CPU (rendering + x264). Choose Eco on laptops.
- In accelerated mode, many short lines are compressed into a few seconds of footage. Episode subtitles skip overlapping lines (burned-in captions show all of them).
- Dialogue still repeats occasionally over long runs, despite anti-repetition.
- The Windows build is untested (see above). First-run issues on Windows are possible; please send `rtv.log`.
- HLS through Safari adds about 6–12 s of delay.
