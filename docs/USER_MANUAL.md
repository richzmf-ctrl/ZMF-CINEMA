# WorldFamilyTree RTV V0.1.0 — User Manual

## 1. What you are running

WorldFamilyTree RTV simulates a 24-hour reality-competition house.

**What is simulated:**
- Every houseguest is an autonomous AI character with 20 personality traits, needs, moods, memories and relationships.
- Each character knows only what they saw, heard or were told.
- Characters decide for themselves where to go, whom to talk to, what to say, whom to trust, whom to nominate and how to vote.
- Competitions are resolved from each character's attributes, fatigue and chance. J.A.R.V.I.S. never chooses winners.

**What the production does:**
- Watches the house through live cameras.
- Records the program feed.
- Turns it into episodes.

**What you control:**
- Which camera is on air
- Which microphone you hear
- How fast time runs
- Which episodes are published

You never control the houseguests.

## 2. Installation

1. Unzip the release to a folder you can write to, for example `C:\WorldFamilyTreeRTV`.
2. Install the dependencies (optional; nothing downloads without your approval):
   - Right-click `tools\install_dependencies.ps1`, then choose **Run with PowerShell**.
   - **FFmpeg** (recommended) is needed for the live stream to iPhone and for MP4 episodes. Without it, the house, cameras and control room still work.
   - **llama.cpp + a GGUF model** (optional) lets a local language model rephrase dialogue lines. Without it, the built-in J.A.R.V.I.S. dialogue grammar is used.
   - The script prints every URL before downloading and asks for **Y** each time.
3. Run `WorldFamilyTreeRTV.exe`.

**Hardware target:** Intel Core i7, 16 GB RAM, GeForce GT 1030 or better, Windows 10/11 x64.
- The startup benchmark chooses a quality mode automatically.
- You can change it in **22 Performance & Quality**.

**Where your data lives:** `%LOCALAPPDATA%\WorldFamilyTreeRTV\`. This folder holds:
- the network database
- checkpoints
- DVR recordings
- episodes
- logs
- exports

## 3. Command-line options

| Option | Meaning |
|---|---|
| `--gedcom FILE` | Import your own GEDCOM file instead of the fictional demo family |
| `--cast N` | Number of houseguests (8 to 24, default 12) |
| `--eco` / `--standard` / `--ultra` | Force a quality mode (skips the benchmark) |
| `--accelerated` | Start in accelerated time |
| `--port N` | RTV+ port (default 8642) |
| `--no-stream` | Do not run the live encoder |
| `--no-server` | Do not open the RTV+ server at all |
| `--llm` | Use a local llama-server on 127.0.0.1:8080 if one is running |
| `--fresh` | Ignore checkpoints and cast a new season |
| `--data DIR` / `--runtime DIR` | Content and state folders |

`zmf_rtv_server.exe` takes the same options without the window. It also accepts:
- `--mode reality|accelerated|broadcast|pause`
- `--speed X`
- `--quality eco|standard|ultra`
- `--seed N`
- `--run-seconds N`

## 4. The control room

- **Top bar:** live status badge (LIVE, ACCELERATED ×N or PAUSED), the simulation clock, the season phase, and quick time-mode buttons.
- **Left sidebar:** the 23 production apps. Click one, or use the arrow keys.
- **Bottom bar:** episode status and the RTV+ address.

Keyboard shortcuts:

| Key | Action |
|---|---|
| `1`–`9` | Put that camera on program |
| `Space` | Pause / resume |
| `F11` | Fullscreen program monitor |
| `Esc` | Leave fullscreen |

| # | App | What it does |
|---|---|---|
| 1 | Program Monitor | The on-air picture, rendered live. Camera buttons, director (auto) and fullscreen. Shows the sim time of the frame. |
| 2 | Multiview | Previews of all cameras. Click one to take it to air. Each preview shows how old it is. |
| 3 | Camera Control | Per camera: take to air, zoom, auto-tracking on/off, follow the nearest houseguest. |
| 4 | Audio Mixing Desk | One lapel-mic channel per houseguest with level meter, volume, mute and solo. Also program, room and mute monitoring, and the local speakers switch. |
| 5 | Time Control | Reality, Accelerated (×5 to ×300), Broadcast and Pause; slow-down-for-events toggle; manual checkpoint. |
| 6 | Houseguests | Live activity and room, traits, needs, season statistics and recent memories. |
| 7 | Relationships | Opinion heat-map. Hover a cell for friendship, trust, loyalty, resentment, suspicion and rivalry. |
| 8 | Alliances & Strategy | Alliances the houseguests formed, current targets and vote intentions, and private conversations happening now. |
| 9 | Game Board | HOH, Veto, nominees, jury, remaining houseguests and next event, plus the week-by-week history with vote counts. |
| 10 | Competition Live | The running competition: description, commentary, standings and progress. |
| 11 | Live Transcript | Every spoken line with speaker, room and time. Whispers are marked. Lines rewritten by the local LLM are tagged. |
| 12 | Diary Room | Confessionals only. Other houseguests never hear these. |
| 13 | Event Log | Every game event, including strategy detail. |
| 14 | Episodes | Produce an episode now, see each episode's live-footage and reconstructed scene counts, and approve or publish. |
| 15 | Release Schedule | Automatic episodes on/off, require-approval toggle and target length. |
| 16 | RTV+ Devices | Pairing address and code, paired devices with Revoke, and real fan-vote tallies. |
| 17 | Family Tree | Imported people with dates, branch, confidence and living status. Export to GEDCOM. |
| 18 | VoiceDNA | Each houseguest's voice design and inheritance. **Play sample** plays it on your speakers. |
| 19 | Casting & Careers | Every contestant ever cast, with source label and career statistics. |
| 20 | Network History | All seasons with winners, and the Hall of Fame career leaders. |
| 21 | Storage Manager | DVR, episode and database sizes, disk space, the DVR limit, and deleting old DVR sessions. |
| 22 | Performance & Quality | Measured frame time, fps, simulation speed, CPU and RAM; quality mode; re-run the benchmark. |
| 23 | JARVIS & System | Which AI back-ends are active, the speech on/off toggle, security notes and the system log. |

## 5. Time modes

- **Reality:** one simulated second per real second. The house runs around the clock: houseguests sleep at night, eat, shower and talk.
- **Accelerated:** ×N speed.
  - Speech audio is not synthesized at high speed. Captions and the transcript continue.
  - With *slow down for events* on, the house drops to 1× for ceremonies and competitions.
  - The live badge always says **ACCELERATED ×N**, so accelerated footage is never presented as real-time.
- **Broadcast:** 1× with the automated director (camera 16) on program.
- **Pause:** the simulation freezes and the feed shows **PAUSED**.

**When the program is closed,** the house is offline. On the next start it resumes from the last checkpoint and logs a note that the network was offline. No footage is invented for the offline period.

## 6. RTV+ on iPhone

1. Connect the iPhone to the same Wi-Fi, or to your own VPN.
2. In Safari, open the address shown in **16 RTV+ Devices**, for example `http://192.168.1.20:8642/`.
3. Enter the 6-digit pairing code. The code:
   - is valid for 10 minutes;
   - works only once;
   - locks pairing for 60 seconds after 5 wrong tries.
4. Optional: Share, then **Add to Home Screen**.

What the app offers:
- **Live:** HLS video and sound of the program feed, camera switching, audio source, who is talking, and the live transcript.
- **House:** houseguests and relationships.
- **Game:** board, competition, fan-favourite vote and timeline.
- **Episodes:** watch published episodes.
- **Settings:** spoiler-free mode (hides strategy, alliances and whispers), production controls, and forgetting the device.

**Delay:** live video lags real time by roughly 6–12 seconds (HLS segments).

**Fan-favourite votes** come only from paired devices: one vote per device per season, and a new vote replaces the previous one. If nobody votes, there is no fan favourite. Audience numbers are never simulated.

## 7. Episodes

Episodes are cut automatically after nominations, after the veto meeting, after each eviction, and after the reunion. You can also produce one manually with **14 Episodes → Produce episode now**.

The editor builds each episode as follows:
1. It picks the most important events of the period.
2. It looks up each moment in the DVR recording of the program feed.
3. It assembles a cold open with a narrated host voice and original procedural music.
4. It adds the scenes, with subtitles from the actual dialogue.
5. It adds a "next time" card and credits.
6. It writes `WFT_SxxEyy.mp4` with subtitles, plus a thumbnail.

If a moment happened while it was not on the program feed, it appears as a card labelled **RECONSTRUCTED SUMMARY — NOT FOOTAGE**. Footage is never fabricated.

With *Require my approval* on, episodes wait in **14 Episodes** until you click **Approve & publish**. Only published episodes are visible in RTV+.

## 8. Your family tree

**Importing:** start with `--gedcom path\to\family.ged`.
- Each person receives a permanent ID (`WFT-000123`).
- Confidence, branch (documented, unverified or fictional) and living status are kept with the record.

**Casting rules:**
- **Living people are never cast** unless their genealogy record is marked *cast approved* by you.
- The same applies to realistic likenesses and voice recordings: they need the person's permission, which you record in the genealogy data.

**Labelling:** cast characters carry an on-screen label, such as *SIMULATED CHARACTER: fictional interpretation of a historical family-tree record*.
- Their behaviour in the show is simulation.
- It is never presented as something the real person did.

**Export:** **Export GEDCOM** writes your genealogy only. Show events are never included.

## 9. Seasons and network history

When a season completes (winner, reunion), results are stored in the following places:
- career statistics per contestant: wins, HOH, veto, nominations and jury votes;
- past relationships and betrayals;
- the Hall of Fame.

The next season is cast automatically. Returning players remember previous seasons.

## 10. Shutting down

Close the window. The application then:
1. saves a checkpoint;
2. stops the live encoder;
3. shuts down cleanly.

If the PC crashes, the next start resumes from the most recent automatic checkpoint. Checkpoints are taken every 30 seconds and at every phase change.
