# Troubleshooting

Logs are in `%LOCALAPPDATA%\WorldFamilyTreeRTV\logs\rtv.log`. The live encoder's own log is at `...\hls\ffmpeg_live.log`. **23 JARVIS & System** shows the most recent log lines.

## Startup

| Symptom | Cause / fix |
|---|---|
| "could not start: cannot open house" or "content not found" | The `data` folder must sit next to the exe. Re-extract the zip, keeping the folder structure. |
| "GEDCOM import failed" | Your file is not valid GEDCOM 5.5/5.5.1. Check the line numbers in the message. Try exporting again from your genealogy program as UTF-8. |
| "Checkpoint could not be loaded; starting a new season" | The latest checkpoint is incompatible or damaged. The previous season stays in Network History. Start with `--fresh` to skip recovery on purpose. |
| Window opens, then closes immediately | Run from a command prompt to see the message, and check `rtv.log`. Windows 7/8 are not supported. |
| Very slow start | The first start benchmarks rendering for about 1 s. Imports of very large GEDCOM files (100k+ people) can take longer. |

## Graphics and performance

| Symptom | Cause / fix |
|---|---|
| Log says "Direct3D 11 unavailable; using GDI presentation" | Common over Remote Desktop or with very old drivers. Everything still works, but scaling is less smooth. Update the GPU driver. |
| Low feed fps (22 Performance shows a red bar) | Choose **Eco** in 22 Performance & Quality. Close other heavy programs. Rendering runs on the CPU in V0.1.0, so CPU speed matters more than the GPU. |
| Fans loud / CPU high | Eco mode, or pause the house when you are not watching. The live encoder (FFmpeg x264) uses one to two cores. |

## Streaming and iPhone

| Symptom | Cause / fix |
|---|---|
| "FFmpeg not found" | Run `tools\install_dependencies.ps1`, or put `ffmpeg.exe` in the `tools` folder. |
| iPhone cannot open the address | The phone must be on the same network. Check that Windows Firewall allows `WorldFamilyTreeRTV.exe` on **Private** networks. Guest Wi-Fi often blocks devices from seeing each other. |
| "RTV+ only serves the local network / VPN" | The request came from a public address. This is intended: RTV+ is never exposed to the internet. Use your own VPN, such as WireGuard or Tailscale, to watch away from home. |
| "invalid or expired pairing code" | Codes last 10 minutes and work once. Open 16 RTV+ Devices for the current code. After 5 wrong tries, wait 60 s. |
| Video does not play in a desktop browser | Chrome and Firefox lack native HLS. The app then shows program snapshots. Use Safari (iPhone/Mac) for live video. |
| Video stalls after a quality change | The encoder restarts. Wait about 10 s and reload. |
| Port 8642 in use | Start with `--port 8650` (or another free port). |
| No sound on iPhone | Tap **Tap for sound** (iOS starts video muted). Speech is only synthesized at 1× time. In accelerated mode the feed is silent apart from the badge. |

## Episodes

| Symptom | Cause / fix |
|---|---|
| "skipped: nothing has happened in this window yet" | No significant events happened since the last episode. Try again later. |
| Episode is mostly "RECONSTRUCTED SUMMARY" cards | The important moments were not on the program feed, or the DVR was off or full. Keep the live encoder running. Raise the DVR limit in 21 Storage Manager. |
| Episode status "failed" | See `rtv.log`. Usually the disk is full or FFmpeg is missing. |
| Episode not visible on the iPhone | It is waiting for approval: 14 Episodes, then **Approve & publish**. |

## Dialogue AI

| Symptom | Cause / fix |
|---|---|
| "Local LLM not reachable" | Start `tools\start_llm.ps1` first, then the app with `--llm`. Without it, the built-in dialogue grammar is used. This is expected and fully functional. |
| LLM makes the house slow | Lines are generated asynchronously, with a timeout that falls back to the built-in line. Use a smaller GGUF model (1–3B, Q4). |

## Storage

DVR recordings are capped by the limit in 21 Storage Manager (default 4 GB). The oldest segments are deleted first. Episodes and the database are never deleted automatically.
