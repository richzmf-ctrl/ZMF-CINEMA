# Architecture

```
engine/            ZMF Reality Engine (no game-specific code)
  core/            Math, JSON, logging, RNG, thread pool
  platform/        OS abstraction: files, processes, clocks, system stats, network interfaces
  render/          Image/Canvas 2D, meshes, multi-threaded software rasterizer, baked font
  anim/            Articulated avatars, poses, expressions, viseme lip-sync
  audio/           Formant speech synthesizer, per-mic mixing desk, procedural music, WAV I/O
  net/             HTTP/1.1 server and client, loopback TCP pipe
  video/           FFmpeg discovery, live HLS/DVR encoder, clip/still/concat helpers
  win32/           Direct3D 11 + GDI presenter, waveOut audio (Windows only)
game/              WorldFamilyTree RTV
  house/           House description (ZSD JSON), geometry builder, navigation grid, validation
  family/          GEDCOM import/export, family tree, VoiceDNA inheritance
  cast/            Contestants, careers, casting director
  agents/          Personality traits
  sim/             World (houseguests, needs, activities, perception, memory, relationships),
                   ConversationSystem (dialogue acts + realization), Season (game rules), Competition
  ai/              Local LLM client (llama-server on loopback, optional)
  production/      Cameras + director + broadcast graphics, episode producer, DVR index
  net/             SQLite network database (seasons, checkpoints, contestants, episodes, devices, votes)
app/
  Runtime          Owns everything; threads for simulation, live feed and episode production; web API
  ProducerUI       Control room with 23 apps, drawn into an Image (platform independent)
  main_win.cpp     Windows window, input, presenter, audio
  main_server.cpp  Headless server
  ui_snapshot.cpp  Renders every UI app to BMP (automated checks)
data/              House, fictional demo GEDCOM, RTV+ web app
tests/             Unit, simulation and full-season rule tests
tools/             Acceptance script, packaging, dependency installer, LLM launcher, font baker
```

## Threads

| Thread | Work |
|---|---|
| Simulation | `World::update` in steps of 0.25 sim-seconds or less. Time scale comes from the time mode. The director is updated every second, along with meters, the event archive, real fan votes, episode boundaries and checkpoints. |
| Feed | Builds a camera snapshot under the world lock, then renders outside it (thread pool). It also mixes program audio at 1×, feeds the encoder and writes the DVR timeline. Camera previews are rendered in rotation. |
| Episodes | Waits for the DVR to close the segment, cuts the episode with FFmpeg, then stores and publishes it. |
| HTTP | One thread per connection. Every request is checked against the LAN-only rule and then a device token. |
| UI (Windows) | Renders the control room at 30 fps and presents it through D3D11 or GDI. |

All world access holds `Runtime::worldMutex`.

## Honesty rules in code

- The badge text always comes from the real time scale: `LIVE`, `ACCELERATED xN` or `PAUSED`.
- Before a new encoder starts, the HLS folder is cleared, so stale segments are never served as live.
- Episode scenes use only DVR footage located through the sim-time timeline. Anything else is a labelled `RECONSTRUCTED SUMMARY - NOT FOOTAGE` card.
- On recovery, the log records that the network was offline. No footage exists for that time, and none is generated.
- The fan favourite comes only from real votes by paired devices.
- Competition results are computed from attributes plus a seeded RNG. Votes and nominations come from each houseguest's own relationships and knowledge.
