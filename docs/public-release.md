# Before 1.0

What's left before Hark's first public release, and what hasn't been tested yet. How releases are built, signed and published is in [distribution.md](distribution.md).

## Open

- [x] Sparkle update key: generate it and put the public half in `Resources/Info.plist` as `SUPublicEDKey` (distribution.md, "Update signing key").
- [x] Update feed and DMGs on this repository's GitHub Releases. The feed URL ships in every copy and can't change afterwards, so it must be final before the first public build.
- [x] Re-measure the README timing tables on a current release build.
- [x] Show a pending update on the menu bar icon. With automatic install off, a found update is only visible as a row in the menu popover (`Support/Updater.swift`, `UI/MenuBarController.swift`).
- [x] Make sure Hark's log entries are kept, and document how to read them for bug reports.
- [ ] Cut the first public release from `main` (distribution.md, "Cutting a release" and "Publishing an update").

## Not tested yet

- Updates between Developer ID signed builds were tested locally: delta and full DMG, silent and interactive, with the permissions kept. They haven't yet gone through GitHub's live `releases/latest/download` redirect.
- Launching on macOS 15. The Swift back-deployment library it needs is bundled, but it hasn't been run on a macOS 15 Mac.

## Done

- MIT licence; third-party code and model notices on the Acknowledgements page (General › Acknowledgements).
- Model licences checked against each model card. Speech models are CC-BY-4.0 (credited in the app), Qwen3 is Apache 2.0. Bark 3 Clean (relicensed upstream to CC-BY-NC-4.0) and Gemma 3 (use restrictions that must be passed on to users) were removed from the suggestions.
- FluidAudio is built with speech recognition only (no text-to-speech, diarization or text normalizer), so none of their bundled data ships.
- Every suggested model downloads from a pinned commit (distribution.md, "Model downloads").
- Developer ID signing, notarization and stapling, checked with `spctl`.
