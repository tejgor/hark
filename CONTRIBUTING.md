# Contributing

Thanks for helping. Bug reports, fixes and ideas are all welcome; for anything bigger than a small fix, open an issue first so we can agree on the approach.

## Setup

An Apple Silicon Mac with macOS 15+ and Xcode 26+. [CLAUDE.md](CLAUDE.md) is the map of the codebase: where things live, how they're wired, the design system, and why a few things are the way they are. Read it before a larger change.

| Goal | Command |
|---|---|
| Compile check | `swift build` |
| Pure logic tests | `swift test --filter HarkCoreTests` |
| See every UI surface without launching | `.build/debug/Hark --snapshot <dir> [filter]` (PNGs, light and dark, sample data) |
| Build the real app | `./scripts/build-app.sh` (output in `build/Hark Dev.app`) |
| Build, install and relaunch | `./scripts/install.sh` |

- `swift build` is enough for compile checks and snapshots. Running dictation needs the xcodebuild build, which compiles MLX's Metal shaders.
- The dev build is "Hark Dev", a separate app from a released Hark, with its own permissions, settings and history; it never updates itself.
- Without an Apple Development certificate the app is signed ad hoc, and macOS asks for Accessibility again after every rebuild. Signing into Xcode with any Apple ID (Settings › Accounts) gives you a free Apple Development certificate; the build script picks it up, and the permissions then survive rebuilds.
- `CHANNEL=release` builds need a Developer ID certificate; you don't need them to contribute.

## Changes

- Keep pull requests focused on one thing, and describe what you tested.
- Logic in `Sources/HarkCore` comes with a test in `Tests/HarkCoreTests`.
- UI changes: include before/after snapshots (`--snapshot`) and use the shared components and `Theme` tokens rather than new colours or fonts.
- Changes to cleanup or command prompts: run the probes before and after (`Hark --cases scripts/probes/cleanup.json`, `Hark --commands scripts/probes/commands.json`, then `commands-heldout.json`) and include the scores.
- Key-up to inserted text is the number Hark is built around, so keep slow work off that path.

By contributing you agree that your contributions are licensed under the [MIT licence](LICENSE).
