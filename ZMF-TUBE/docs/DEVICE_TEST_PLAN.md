# Device Test Plan & Acceptance Test (results: UNVERIFIED)

Run these steps on the iPhone 16 Pro after installing the signed IPA. Record each result. Nothing below has been executed yet.

## A. Short-clip benchmark (run first)
1. Create → Hardware & benchmark → **Run real benchmark**. Record GPU GFLOPS, CPU GFLOPS, thermal state and available memory.
2. Import one 30-second MP4, then Create → Reality Remake → **Analyze**. Record the time from the CHRONOS queue, the shot count and the transcript segments.

## B. Background-processing test
1. Queue an analysis of a 5-minute video. Press Home while it runs.
2. Record what happens: the job pauses ("Interrupted — will resume"). With the phone on power overnight, iOS may grant BGProcessingTask time.
3. Force-quit and relaunch. Running jobs should return to *Queued* with "Recovered after app was suspended or terminated."

## C. 30–60 s proof of concept — what v0.1.0 can and can't do
| # | Requirement | Expected in v0.1.0 |
|---|---|---|
| 1 | Source video import | Pass |
| 2 | Automatic scene detection | Pass |
| 3 | Character analysis (faces/bodies) | Pass (counts only; no identity) |
| 4 | Actor replacement assignments | Pass (casting) |
| 5 | Original digital actors | Pass (custom characters → actors) |
| 6 | Professional AI headshots | **Fail — missing model** |
| 7 | Appearance DNA conditioning | **Fail — no generation model to condition** (references are stored) |
| 8 | Performance DNA extraction | Pass |
| 9 | Voice DNA generation | Partial — system or Personal Voice synthesis; no cloning |
| 10 | Realistic environment reconstruction | **Fail — missing video model** (text plans only) |
| 11 | Genuine evolving generated frames | **Fail — missing video model** |
| 12 | Two interacting characters | Pass only with filmed footage |
| 13 | Multiple camera angles | Pass only with filmed footage |
| 14 | Newly generated dialogue | Pass (JARVIS script + synthesis) |
| 15 | Consistent actor appearance | N/A without generation |
| 16 | Lip sync | **Fail — missing model** |
| 17 | Automatic editing | Pass (assembly) |
| 18 | Final MP4 export | Pass |
| 19 | Playback inside ZMF TUBE | Pass |

**Overall acceptance test: NOT PASSED.** Items 6, 7, 10, 11, 15 and 16 need an on-device video, image and lip-sync model that doesn't exist for iPhone yet.

## D. Hybrid workflow you can run today
1. Create a custom character "Maya" and another, "Leo". Use **Create a new digital actor** on each.
2. On each actor's Voice tab, pick a system voice or your Personal Voice.
3. Productions → new production → add an episode → paste a short two-character script → **Build shot list**.
4. Film each shot with the iPhone camera (Shot → Film this shot).
5. Episode → **Voice all dialogue**, then **Assemble & export MP4**.
6. Watch it in Library → All my videos, then schedule a premiere in Release calendar.
