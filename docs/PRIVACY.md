# Privacy

WorldFamilyTree RTV runs entirely on your own computer. **No account, no cloud service and no telemetry.**

## Data stored locally (`%LOCALAPPDATA%\WorldFamilyTreeRTV\`)

| Data | Where | Notes |
|---|---|---|
| Imported genealogy (GEDCOM) | `network.db` | Names, dates, places and notes from your file. Kept separate from show data. |
| VoiceDNA voice designs | `network.db` | Synthetic parameters only. No audio recordings unless you add them yourself. |
| Contestants, careers, seasons, episodes list | `network.db` | Simulation data. |
| Paired devices | `network.db` | Device name you entered, pairing time, last-seen time, and the **SHA-256 hash** of the token (not the token itself). |
| Fan votes | `network.db` | One vote per paired device per season. |
| Checkpoints | `network.db` | The last 12 simulation states. |
| DVR recordings | `dvr\` | The program feed. Rolling limit, oldest deleted first. |
| Live stream segments | `hls\` | Short rolling buffer, deleted continuously. |
| Episodes | `episodes\` | MP4, subtitles and thumbnail. |
| Logs | `logs\` | Technical logs. No genealogy content beyond names in casting messages. |
| Exports | `exports\` | GEDCOM files you export. |

## What never leaves the computer

- **Recordings, episodes and live video** are served only to your paired devices on your local network or VPN. They are never uploaded.
- **Genealogy data** is never transmitted.
- **The optional local language model** runs on `127.0.0.1`. Prompts contain only fictional character names, traits and the intended line.

## Downloads

The only internet access is `tools/install_dependencies.ps1`, and only when you run it and approve each download (FFmpeg, llama.cpp, a model file). During gameplay the application makes no internet connections.

## Real people

- **Living people** from your tree are not cast unless you mark the record *cast approved*.
- **Realistic likenesses and voice clones** of living people require their permission. Record it in the genealogy data before you use any such material.
- **Labelling:** characters derived from family records are labelled on screen as fictional interpretations. Simulated behaviour is never presented as something a real person did.
- **No invented evidence:** the application never adds simulated events to genealogy records or exports.

## Deleting data

- Close the application and delete `%LOCALAPPDATA%\WorldFamilyTreeRTV\`.
- To remove only recordings, use **21 Storage Manager**, or delete the `dvr` and `episodes` folders.
