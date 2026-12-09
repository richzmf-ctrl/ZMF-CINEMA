# Changelog

## V0.1.0 — first vertical slice (2026-12)

### Engine (ZMF Reality Engine)
- C++17 engine with no third-party game engine.
- Multi-threaded software rasterizer lit by the house light sources, with sky/daylight and a level-of-detail bias.
- Direct3D 11 window presentation, with a GDI fallback.
- Articulated avatars with walking, sitting, sleeping, expressions and viseme lip-sync.
- Formant speech synthesizer with per-character voices, and a per-microphone mixing desk.
- Procedural original music.
- JSON, SQLite persistence, an HTTP server and FFmpeg integration.

### House and simulation
- "Generations House": 25 rooms, including the diary room, HOH suite, secret room, competition arena and jury house.
- Navigation grid with A* pathfinding and reachability validation.
- Houseguest AI:
  - 20 traits, needs, moods and memories;
  - first-hand knowledge only (no omniscience);
  - a relationship model and strategic targets;
  - utility-based activity choice and a day/night routine.
- Dialogue:
  - conversations from dialogue acts chosen by personality and knowledge;
  - template realization with anti-repetition;
  - optional rewriting by a local LLM;
  - whispers, eavesdropping, alliances, deals, betrayals and showmances.
- Season rules:
  - HOH and veto competitions computed from attributes;
  - nominations, veto meeting, live eviction with HOH tie-break;
  - jury, final HOH, jury questions and vote, winner, reunion;
  - twists: double eviction, secret room, hidden immunity.

### Production
- 19 live cameras (PTZ, auto-tracking) with an automated director.
- Reality, accelerated, broadcast and pause time modes, with honest on-screen labels.
- Live HLS stream, DVR recording and a sim-time timeline.
- Automatic episode editor: MP4 with subtitles, thumbnail, host narration and music. Unrecorded moments become labelled reconstruction cards.
- Checkpoints every 30 s and at phase changes; crash recovery.

### Family tree
- GEDCOM 5.5 import and export with permanent character IDs.
- Confidence, branch and living-status labels.
- Living people are never cast without approval.
- VoiceDNA: 100/80/60/40/20 % inheritance, the generation-5 independent-anchor rule, and anchor versioning.

### Network
- RTV+ iPhone PWA: pairing, live HLS, cameras, transcript, houseguests, relationships, game board, real fan votes, episodes and spoiler-free mode.
- LAN/VPN-only server with hashed device tokens.
- Windows control room with 23 production apps; headless server.
- Network history, careers, Hall of Fame and storage management.

### Fixed during development
- Live encoder deadlock: FFmpeg probing raw audio before opening the video pipe.
- Unreachable pantry, HOH lounge and arena (house layout).
- Duplicate placements when the secret-room twist was active.
- Automatic VoiceDNA anchors overriding owner-defined anchors.
- Dangling temporaries in JSON iteration.
- Blocking `accept()` on shutdown.
- Contestant registry not reloaded on recovery.
- Duplicate first names in a cast.
