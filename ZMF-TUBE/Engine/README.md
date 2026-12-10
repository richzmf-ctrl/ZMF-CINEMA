# ZMF Engine — Minecraft engine for ZMF TUBE (v0.2.0)

A real Minecraft: Bedrock Edition compatible world, built on the open-source
[Dragonfly](https://github.com/df-mc/dragonfly) server (MIT), with:

- **Headless AI players**: real player entities with no game client. Their moves, hits and block breaks go
  through the same server code a human player's do.
- **Server-enforced Lifesteal**: a kill moves one heart from victim to killer (cap 20), zero hearts means
  eliminated, and a living player can pay a heart to revive someone. The ledger is saved in `lifesteal.json`.
- **Gameplay recordings**: one JSON-lines file per recorded player (pose, attack, hurt, kill, death, block
  break/place, pickup, chat) flushed every 5 seconds.
- **Limits enforced**: 10 AI players online, 6 recordings at once.
- Optional network listener so real Minecraft: Bedrock clients can join the same world.

## Status — read this before believing anything works on a phone

| Piece | Status |
|---|---|
| Lifesteal rules, AI players, wood gathering, sword crafting, recordings | Tested on Linux with `go test` (10 AI players, real kills) |
| Compiles for iPhone as `ZMFEngine.xcframework` | Yes — built in CI with `gomobile bind ./mobile` |
| Linked into the ZMF TUBE app | Yes, from v0.2.0 (the IPA workflow builds the framework first) |
| Run on a physical iPhone | **Never** — capacity targets are unverified |
| World terrain | Simple generated hills, trees and ores (own generator); real Bedrock worlds can also be opened |
| AI behaviour | Utility AI in Go (flee, fight, hunt, follow, hide, gather wood, craft a sword). Strategy (goals, allies, chat) is set by the app's brains. No building or real pathfinding |
| Mobs, redstone, Nether/End content | Not provided by Dragonfly |
| POV video | Drawn by the app (SceneKit) from `Pose` and `Blocks`; flat-coloured blocks, no Minecraft textures |

## Test

    go test ./...
