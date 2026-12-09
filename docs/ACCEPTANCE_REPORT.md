# WorldFamilyTree RTV V0.1.0 - automated acceptance run

Date: 2026-12-09 04:36 UTC  Host: Linux x86_64, 4 cores

| Check | Result | Detail |
|---|---|---|
| Automated test suite | PASS | 19 passed, 0 failed (23.1s) |
| Server starts, casts a season, opens RTV+ | PASS | 0.5 s to ready |
| API refuses unpaired requests | PASS | HTTP 401 |
| Wrong pairing code rejected | PASS | HTTP 401 |
| Pairing issues a device token | PASS | token length 48 |
| Pairing code is single use | PASS | reuse HTTP 401 |
| Live status API | PASS | Move-in / Day 1  10:00:05 / LIVE |
| RTV+ web app served | PASS | HTTP 200 |
| 16+ live cameras listed | PASS | 19 cameras |
| Live HLS playlist + segment (token in URI) | PASS | h264,1280,720 aac  h264,1280,720 aac  |
| HLS segments refused without token | PASS | HTTP 401 |
| Program snapshot | PASS | 388854 bytes |
| Fan vote recorded (one per device, re-vote replaces) | PASS |  |
| Episode exported to MP4 and served | PASS | video audio subtitle 41.596213  |
| Episode supports byte ranges (iPhone playback) | PASS | HTTP 206 |
| Performance metrics reported | PASS | feed 1280x720@20, 18.6 fps, render 50 ms, sim 60x, CPU 56%, RAM 40 MB |
| Crash recovery from checkpoint (kill -9) | PASS | Recovered season 1 from checkpoint at Day 1  12:00:52 (the house was offline while the program was closed; no footage exists for that time). (was Day 1  11:32:32) |
| Paired device still authorised after restart | PASS | HTTP 200 |
| Clean shutdown with checkpoint | PASS | 0.31 s |
| Control-room UI renders all 23 apps | PASS | 23 screenshots in ui/ |

**20 passed, 0 failed.**
