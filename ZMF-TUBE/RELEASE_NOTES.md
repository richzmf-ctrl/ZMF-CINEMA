# ZMF TUBE v0.2.0 — Lifesteal SMP & Virtual POV Engine

## New
- **Lifesteal SMP — Season 1** (Create → Lifesteal SMP). A Minecraft Bedrock-format server world runs inside the
  app with up to 10 AI players who have no game client and need no accounts. Kills move a heart, 0 hearts
  eliminates, a player can give up a heart to revive someone. All enforced by the server, saved between sessions.
- **AI creators with minds**: 10 starter personalities (editable, add your own). Each keeps memories of real
  events, a goal, allies and rivals. Apple's on-device model picks strategy and chat one player at a time;
  rule-based instincts take over when it is unavailable or the phone is hot. Bodies gather wood, craft a sword
  from real recipes, fight, flee, follow and hide.
- **Admin-only live stream**: watch any AI player's first-person view live, with hearts, health, held item, the
  player's current thinking and a live event feed. Behind Face ID when the lock is on.
- **POV recording**: record up to 6 points of view at once to 848×480 video. Recordings land in your library as
  private videos; publish one directly or cut several together in the Video editor first.
- Optional: let a real Minecraft Bedrock client on your Wi-Fi join the world.

- **Minecraft-style look** (build 14+): textured blocks, tall grass, flowers, ponds, beaches and stone mountains,
  three times the view distance, sky gradient with distance haze, and a HUD with hearts, hunger, hotbar,
  crosshair and hand — on the live stream and burned into recordings. Built-in textures are ZMF originals;
  import your own Bedrock resource pack (.mcpack/.zip) under SMP worlds to use the game's block textures.
- **Several SMPs**: create as many worlds as you like, rename them, mark them ended, delete them. One runs at a time.
- **Voices**: one tap gives every actor and SMP creator their own Apple system voice; SMP chat is spoken aloud
  on the live stream.
- **Isolated House**: an original reality-competition show simulator (Head of House, nominations, Safety Pass,
  eviction votes, jury finale) with Confession Room lines written by the on-device model and voiced. Each week
  can be turned into a Productions episode (script + shot list). Every houseguest wears a lapel mic and mic pack
  in their wardrobe and in every Confession Room scene.

## Known limitations
- **Never run on a physical iPhone.** The engine is tested on a build computer only. The 10-player and
  6-recording targets are goals, not verified capacity. Recording frame rate is measured and shown.
- The picture is drawn by ZMF TUBE, not Minecraft, so it is close to but not identical to the game: no clouds,
  no animated water, box-shaped players, simple lighting. The app ships no Mojang artwork.
- **Neural video generation is still not available.** No video model has a working iPhone runtime in this app;
  Isolated House and other productions produce scripts, shot lists and voice, not generated footage.
- Bedrock Edition format (via Dragonfly), not Java Edition. No mobs, redstone, Nether or End.
- iOS suspends apps in the background: the season is saved and stopped when you leave, and resumes on return.
- No AI voices or commentary, no automatic multi-POV editing, no per-creator upload schedules yet.
- Play is simple: no building, no mining for ore, straight-line movement instead of pathfinding.

# ZMF TUBE v0.1.1 — Cast Memory & Book to Screenplay

## New
- **Series cast memory.** Every production keeps one cast list for the whole series. "Series cast memory" shows who plays who, which episodes each role appears in, and a dated history of every recast. One tap locks the whole cast.
- **Tag characters on source shots — including Minecraft-style game characters.** In a scene manifest, draw a box around a character and choose the role. The app remembers the look of that region (Vision image feature print + colour signature), so it does not depend on human-face detection.
- **Find the remembered cast in later episodes.** "Find remembered cast in every shot" suggests roles on a new source video. Suggestions are never applied silently: confirm or reject each one, or confirm all. Confirming teaches the memory another look.
- **Cast carried into episodes.** "Create episode from this manifest" puts the confirmed characters on each shot, and JARVIS reconstruction prompts name the characters and their actors.
- **Voices follow the series cast.** Dialogue is voiced with the actor assigned in the series cast list, in every episode.
- **Book to Screenplay.** Import a PDF, EPUB or text file. Choose a season (episode count and minutes per episode) or a feature film (length). JARVIS reads the whole book part by part, plans every episode, creates the production with its characters, and writes the screenplay section by section in the CHRONOS queue, saving after every step.
- Export a production's full screenplay as a text file.
- **Open books from Files.** Hold a PDF or EPUB in the Files app, tap Share / Open With and choose ZMF TUBE.
- **Bigger model catalog.** 22 more entries in Model Manager, including LTX-Video 2B (regular and distilled/quantized), stable-diffusion.cpp, AnimateDiff, Wan 2.1 VACE, CogVideoX-2B and more image, language, voice, lip-sync and identity models. The catalog now updates on existing installs. These are catalog entries with honest status: none of the new models can run in the app yet.

## Fixed
- EPUB files could not be chosen or imported. The picker now accepts any file and detects PDF/EPUB from its contents, folder-style EPUBs are supported, and import errors are shown in an alert.
- Dialogue rendering used the character's default actor even when the production's cast list said otherwise.
- "Create episode from this manifest" always numbered into season 1.

## Known limitations
- Cast memory matching is approximate and has not been tuned on a physical iPhone; use the strictness slider.
- Scanned PDFs (pictures of pages) and DRM-protected EPUBs cannot be read.
- Book adaptation needs JARVIS (iOS 26 with Apple Intelligence) and can take hours for a full season.
- A screenplay is not a video: an episode appears on ZMF TUBE once footage is filmed or imported and the episode is exported.
- YouTube links stay reference-only; ZMF TUBE does not download from YouTube.

# ZMF TUBE v0.1.0 — The Mobile Live-Action Revolution

## New
- Native SwiftUI streaming network with five tabs: Home, Discover, Create, Subscriptions and Library. Includes Shorts, channels, playlists, history, watch later, local comments and notifications.
- **Custom Characters**: build original fictional characters without WorldFamilyTree. Includes templates, personality, look, wardrobe, abilities, fictional relationships, casting locks, one-tap "create actor from character" and borrowed Performance DNA.
- WorldFamilyTree GEDCOM import and casting browser, kept in its own database that's never modified by fiction.
- Digital Actor Studio with Appearance DNA references, Voice DNA (system voice or Personal Voice, authorized samples, pronunciations) and Performance DNA (Vision pose extraction).
- J.A.R.V.I.S. on Apple's on-device foundation model with 15 production departments and production memory.
- Reality Remake Engine source analysis: shots, scenes, faces, poses, scene labels, on-device transcript and reconstruction plans.
- MyStreet: Live Action Studio with configurable, renamable and lockable cast slots, auto-casting, three adaptation modes and rights gating.
- Script Studio with section-by-section long-form writing, script → shot list, Shot Studio with filming, import and trimming.
- Dialogue rendering, episode assembly, MP4 export with SRT subtitles, and a non-destructive timeline editor.
- CHRONOS queue with checkpoints, thermal, battery and storage guards, five production modes, deadline feasibility and BGProcessingTask.
- Model Manager with SHA-256 verification and a real Core ML load test. Hardware benchmark. Face ID lock. Internet activity log.
- Ten fictional launch-pack creators and Creator Studio.

## Known limitations
Neural video generation, voice cloning, AI headshots, lip sync, Live Activities, transitions and colour grading are not available yet. See docs/IMPLEMENTATION_STATUS.md.
