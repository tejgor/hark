# Distribution and updates

Hark ships outside the Mac App Store as a Developer ID signed, notarized and stapled DMG, built by `scripts/release.sh`. (The App Store is not an option: its sandbox forbids the global hotkey and pasting into other apps.) Local development builds are a separate app, "Hark Dev", installed by `scripts/install.sh`.

## Decided

- **Goal:** Hark is a free, open-source (MIT) app. Anyone can download it or build it; there is no licensing or hardware gating.
- **Hosting:** the source repo, `tejgor/hark`, published with a fresh squashed history. Its GitHub Releases carry the DMGs, delta updates and the appcast (see "Feed URL").
- **Signing:** Developer ID Application certificate, hardened runtime, notarized with `notarytool`, ticket stapled to both the app and the DMG.
- **Updates:** Sparkle (in-app "Check for updates" plus automatic background updates), EdDSA-signed. A Homebrew cask can be added later on top of the same releases.

What's left before the first public release is tracked in [public-release.md](public-release.md).

## Two apps: Hark and Hark Dev

`scripts/build-app.sh` builds one of two channels (`CHANNEL=dev|release`):

| | Release | Dev (default) |
|---|---|---|
| Built by | `scripts/release.sh` | `scripts/install.sh`, `scripts/build-app.sh` |
| App | `Hark.app` | `Hark Dev.app` |
| Bundle ID | `ai.hark.Hark` | `ai.hark.Hark.dev` |
| Signed with | Developer ID Application | first Apple Development certificate (or `SIGN_ID`) |
| Settings (UserDefaults) | `ai.hark.Hark` domain | `ai.hark.Hark.dev` domain |
| History, timings | `~/Library/Application Support/Hark` | `~/Library/Application Support/Hark Dev` |
| Speech models | `~/Library/Application Support/Hark/Models` | same folder (shared) |
| MLX models | `~/.cache/huggingface/hub` | same (shared) |

macOS keys the Microphone and Accessibility grants on bundle ID and signature, so each app has its own, and so do Launch at login and the menu bar item. Both can be installed at once. The first time Hark Dev runs it copies the release build's settings and history (once; `AppChannel.importReleaseDataIfNeeded`). Deleting a model in either app deletes it for both. If both are running, both react to the dictation key, so quit one. In code, `AppChannel.isDev` tells them apart.

Both channels are signed the same way (inside-out, hardened runtime, the same entitlements), so a dev build hits the same runtime restrictions as a release.

## Versioning

- **Marketing version** (`CFBundleShortVersionString`, e.g. 0.2.0): lives only in `Resources/Info.plist`. `release.sh` bumps it, commits "Release vX.Y.Z" and, once the DMG is notarized, tags `vX.Y.Z`.
- **Build number** (`CFBundleVersion`): derived from the marketing version by `build-app.sh`, `x.y.z` → `x·1000000 + y·1000 + z` (0.1.0 → 1000, 0.2.0 → 2000, 1.4.12 → 1004012), so minor and patch stay below 1000 (`release.sh` checks). Sparkle compares this number, so it has to go up with every release and must not depend on the git history:
  - Until 7 Dec 2026 it was the commit count. The public repo starts from a fresh squashed history, where the count restarts near 1, so every release would have looked older than the builds before it. A version-derived number is the same in any clone (squashed, shallow, rebased) and needs no tag lookup.
  - Every build made before the switch has a lower number (the 0.1.0 test DMG is build 26, local installs were up to 46), so they all see 0.1.0 (1000) and later as newer. Only the 0.1.0 test DMG can't update at all: it has no key.
  - Two builds of the same version have the same number, so a local `CHANNEL=release` install of the released version isn't offered that version again, and is offered the next one. The commit stamp (below) tells such builds apart.
- Every build is also stamped with its commit (`+` if the tree was dirty) and build time, shown at the bottom of General and in the launch log line.
- `HARK_VERSION` and `BUILD_NUMBER` override both for test builds.

## Signing, entitlements and hardened runtime

`scripts/lib/sign.sh` has `sign_app <app> <identity> <entitlements> [--timestamp]`, used by both scripts. Both look the certificate up by name prefix and sign with its SHA-1 hash (`find_identity`): Xcode can leave two certificates with the same name in the keychain, and `codesign` rejects an ambiguous name. `SIGN_ID` takes a hash or a unique name. It signs inside-out, deepest first, never with `--deep`: bundles nested in frameworks (`*.xpc`, `*.app`), then loose Mach-O files in `Contents/Frameworks`, then each framework, then the app. Nested code keeps its own entitlements (`--preserve-metadata=entitlements`); only the app gets `Resources/Hark.entitlements`. Everything gets the hardened runtime.

`Resources/Hark.entitlements` holds one entitlement, `com.apple.security.device.audio-input`; the hardened runtime blocks the microphone without it. No other exception is needed. Tested on 17 Nov 2026 by running the probes on the signed, hardened binary: Phonon-2 (Core ML, Neural Engine), Parakeet v3 (FluidAudio, Core ML) and the MLX cleanup with Qwen3 1.7B (Metal, swift-transformers tokenizer) all ran normally. MLX compiles its Metal kernels on the GPU, which the hardened runtime doesn't restrict, so it needs no JIT or unsigned-memory entitlement. Every binary in the app is signed by Hark's team, so it needs no library-validation exception either. Hark is not sandboxed and can't be: the hotkey is a `CGEventTap` (`Input/HotkeyMonitor.swift`) and pasting posts `CGEvent`s (`Output/TextInserter.swift`), both behind Accessibility.

Two things the hand-assembled app needs that Xcode would otherwise do:

- **Swift back-deployment libraries.** Swift 6.2 links `@rpath/libswiftCompatibilitySpan.dylib`, which is in `/usr/lib/swift` on macOS 26 but not on macOS 15. `build-app.sh` copies every `@rpath/libswift*.dylib` the binary links from the toolchain into `Contents/Frameworks`; the binary's rpaths try `/usr/lib/swift` first, so the OS copy wins where it exists.
- **No personal paths in the binary.** MLX's C++ embeds each source file's absolute path (`__FILE__`), which shipped the build Mac's user name and folder layout (48 strings in the 0.1.0 test build). `build-app.sh` passes `-ffile-prefix-map=<repo>=.` to the C and C++ compilers, so they're relative. The `/Users/runner/...` paths that remain come from a prebuilt library inside FluidAudio, not from this Mac. Check with `strings -a <app>/Contents/MacOS/Hark | grep /Users/`.
- **Pinned dependencies.** Release-channel builds pass `-disableAutomaticPackageResolution`, so they use exactly the versions in `Package.resolved` and fail rather than resolve different ones. After changing a dependency, run `swift package resolve` and commit `Package.resolved`.
- **No coverage instrumentation.** The scheme Xcode generates for the package builds with `-profile-generate` even in Release. `build-app.sh` passes `CLANG_COVERAGE_MAPPING=NO CLANG_ENABLE_CODE_COVERAGE=NO`. (`-enableCodeCoverage NO` is rejected for builds.)

## Model downloads

Models aren't in the app; they download on first use. Every model Hark suggests comes from one fixed commit of its Hugging Face repo, recorded in `ModelCatalog` (`Sources/HarkCore/ModelCatalog.swift`, "Pinned revisions"), never from the repo's moving `main` branch. A commit's files can't change, so someone who later controls a repo can't change what a released Hark downloads.

| Models | Pinned by | Checked how |
|---|---|---|
| Phonon-2 | `ModelCatalog.phonon2`: commit plus a SHA-256 per file, shipped in the app | Each file is hashed against the app's own checksums before the folder is accepted. The finished folder records the commit in `.hark-revision`. |
| Parakeet family (FluidAudio) | `ModelCatalog.speechRevisions`, handed to FluidAudio as `ModelRegistry.revisionOverrides` | FluidAudio downloads from the commit and records it in `.fluidaudio-revision`. |
| MLX cleanup models | `CleanupModelSpec.revision`, passed as `ModelConfiguration(id:revision:)` | The Hugging Face cache stores the snapshot under the commit hash. |

A model the user types in themselves (any MLX repo on the Models page) has no pin and uses that repo's `main`.

**Folders from before the pins** (and after a pin moves) are checked, not thrown away: Phonon-2's files are hashed against the checksums (about a quarter of a second), FluidAudio compares the folder with the pinned commit's file list (needs the network once), and an MLX snapshot is already named by its commit. Files that match are kept; anything else is downloaded again. If that isn't possible (offline), the copy on disk keeps working and the check happens on a later launch.

**Moving a pin forward** is a release decision:

```bash
swift build && .build/debug/Hark --models --pins
```

lists each pin next to its repo's current commit, and for Phonon-2 prints the new checksum lines. Look at what changed upstream, put the new commit (and checksums) in `ModelCatalog`, re-test the model (`Hark --asr`, `Hark --file`, `Hark --commands`), and ship it in a release. People who already have the model download the new version on their next launch. `ModelCatalogTests` fails if a pin isn't a full commit hash.

## Owner setup

Done once per Mac that cuts releases. Both steps need the Apple account, so they're done by the account owner.

1. **Developer ID Application certificate** (only the team's Account Holder can create one):
   - Xcode › Settings › Accounts › your Apple ID › the paid team › Manage Certificates… › **+** › **Developer ID Application**, or
   - Keychain Access › Certificate Assistant › Request a Certificate From a Certificate Authority (saved to disk), then [developer.apple.com › Certificates › +](https://developer.apple.com/account/resources/certificates/add) › Developer ID Application (G2 Sub-CA) › upload the request › download the `.cer` and double-click it.

   Check: `security find-identity -v -p codesigning` lists `Developer ID Application: … (TEAMID)`. Back up the certificate with its private key (Keychain Access › Export as `.p12`) somewhere safe: without the key a new certificate is needed.

2. **Notarization credentials**, stored in the keychain as the profile `hark-notary` (`NOTARY_PROFILE` picks another name). Either:
   - an app-specific password (appleid.apple.com › Sign-In and Security › App-Specific Passwords):
     `xcrun notarytool store-credentials hark-notary --apple-id <Apple ID> --team-id <TEAMID>` (prompts for the password), or
   - an App Store Connect API key (Users and Access › Integrations › Team Keys, Developer role; the `.p8` downloads only once):
     `xcrun notarytool store-credentials hark-notary --key AuthKey_XXXX.p8 --key-id <KEY_ID> --issuer <ISSUER_ID>`

   Check: `xcrun notarytool history --keychain-profile hark-notary` succeeds. Nothing secret is ever written to the repository.

Upkeep:

- The Developer ID Application certificate expires on **18 Dec 2027**. Create a new one before then; copies already shipped keep working, and macOS identifies Hark by team ID, so users keep their permissions.
- Notarization stops working if the Apple ID password changes (app-specific passwords are revoked: create a new one and re-run `notarytool store-credentials`), if Apple's developer agreement needs re-accepting (developer.apple.com), or if the Developer Program membership lapses.

## Cutting a release

```bash
git switch main && git pull
./scripts/release.sh patch        # or minor, major, or an explicit 0.2.0
```

Releases are cut in a checkout of the public repo (`tejgor/hark`), on `main`: the tag and the commit stamped into the app must exist publicly. In particular, the first public release is cut after the squashed history is pushed, from a clone of it, not from the earlier history.

From a clean tree, `release.sh`:

1. sets the version in `Resources/Info.plist` and commits it (with no argument it re-releases the current version; it refuses a version already tagged on another commit),
2. builds the release channel (`CHANNEL=release ./scripts/build-app.sh`),
3. signs with the Developer ID identity, `--options runtime --timestamp`, and verifies (`codesign --verify --deep --strict`, hardened runtime flag, microphone entitlement),
4. notarizes the app (zipped) and staples it, so a copy dragged out of the DMG opens offline too; checks it with `spctl --assess --type execute`,
5. builds `dist/Hark-<version>.dmg` (the app plus an Applications link, `hdiutil`, UDZO), signs it, notarizes and staples it, and checks it with `spctl --assess --type open`,
6. runs the post-release hooks (the Sparkle appcast: see "Updates (Sparkle)"),
7. tags `vX.Y.Z` and prints the DMG path, size and SHA-256, then the exact publishing steps (see "Publishing an update"). It never pushes or publishes.

Notarization takes a few minutes per submission. If Apple rejects one, the script prints Apple's log, which names each problem. A failed run can be re-run with the same version: the version commit is already there.

Options: `SKIP_NOTARIZE=1` signs and packages only (no notarization, version commit or tag; any identity via `SIGN_ID`, dirty tree allowed), for testing. `NO_TAG=1` skips the tag; with no version argument there is no version commit either, which makes a dry run (see "Dry run").

**Dry run.** To rehearse a release with the real certificate, notarization, feed and key, without a commit, tag or upload:

```bash
NO_TAG=1 ALLOW_NO_NOTES=1 APPCAST_DIR=$(mktemp -d) ./scripts/release.sh   # no version argument
```

It needs a clean tree and the current version in Info.plist; the scratch `APPCAST_DIR` keeps the rehearsal's entry out of `dist/appcast`, which the next real release builds on. Ignore the printed publishing steps.

Output (`dist/`, `build/`) is gitignored. Share the DMG directly. The person opening it gets the usual first-launch "downloaded from the Internet" confirmation and no malware warning.

## Updates (Sparkle)

Release builds update themselves with [Sparkle 2](https://sparkle-project.org) (the `Sparkle` package product). `build-app.sh` embeds `Sparkle.framework`, and `sign_app` signs its pieces in Sparkle's documented order: `Installer.xpc`, `Downloader.xpc` (entitlements kept), `Updater.app`, `Autoupdate`, the framework, then the app. The app is not sandboxed, so Sparkle's installer launcher service is not used.

**In the app.** `Updater` (`Support/Updater.swift`) owns the `SPUStandardUpdaterController` and is injected like the other dependencies; snapshots get `Updater.preview(...)`, which never touches Sparkle.

- General has an Updates card with two toggles. "Check for updates automatically" is on by default (`SUEnableAutomaticChecks`) and checks once a day. "Install updates automatically" is off by default; when on, Sparkle downloads in the background and installs when Hark quits. "Check for updates…" sits next to the build line.
- The menu popover has a "Check for updates…" row. When a scheduled check has found a version, the row reads "Hark x.y.z is available" and the menu-bar icon carries a small dot (`MenuBarGlyph`, badged; the `menubar-icon` snapshot shows every state) until the update is installed, skipped or dismissed. An error state shows the warning icon alone.
- Scheduled checks use Sparkle's gentle reminders. The update window opens by itself only with immediate focus (just after launch). Otherwise the update waits in the menu row: a window taking focus while someone dictates into another app would break the paste. A user-initiated check activates Hark first, because as an accessory app it is rarely active and Sparkle's window would open behind the front app.
- Dev builds have no feed: `build-app.sh` removes `SUFeedURL`, `SUPublicEDKey` and `SUEnableAutomaticChecks`, the updater never starts, and General says "Updates are off in this build". A release built without a feed or key (see `NO_SPARKLE` below) says the same, but tells the user to download Hark again.

**Hardening** (in `Resources/Info.plist`):
- `SURequireSignedFeed`: the appcast itself must carry an EdDSA signature (`generate_appcast` adds it), so whoever controls the hosting can't change it.
- `SUVerifyUpdateBeforeExtraction`: the archive's signature is checked before anything is unpacked.
- Sparkle also checks the new app's code signature before installing it, so releases stay Developer ID signed by the same team.

**The update archive** is the stapled DMG from `release.sh`. Sparkle downloads it, checks the signature, mounts it and installs the app inside. `generate_appcast` also makes delta updates against the previous archives in the appcast folder (about 20 KB instead of 23 MB in testing), and Sparkle uses one when the user's version has a delta.

**Before the signing key exists.** `NO_SPARKLE=1 ./scripts/release.sh …` skips the Sparkle checks and the appcast. The updater only runs with both a feed and a key, so a build without them has its updater off for good: people with that copy only get a new version by downloading it again. The test DMG of 0.1.0 (18 Nov 2026) and every local install made before 7 Dec 2026 are such builds; reinstall them once (from the public DMG, or `CHANNEL=release ./scripts/install.sh`).

**Verified on 7 Dec 2026**, with the real key (`SUPublicEDKey` above, private key from the keychain) and builds signed with the Developer ID certificate, through a local feed (`SKIP_NOTARIZE=1`, `SIGN_ID` set to the Developer ID hash, otherwise as in "Testing an update locally"):
- 0.1.1 (1001) and 0.1.2 (1002), build numbers derived from the version; `generate_appcast` made a 1002←1001 delta.
- Silent path: 0.1.1 with automatic install on checked at launch, logged `update available: 0.1.2 (1002)`, downloaded the delta and installed it when quit; the result passed `codesign --verify --deep --strict` and launched as 0.1.2 (1002) with `accessibility granted, microphone granted`.
- Interactive path and the dot: a fresh 0.1.1 with automatic install off and `SULastCheckTime` set so the scheduled check ran about 45 s after launch (not "immediate focus") held 0.1.2 back: `update 0.1.2 waiting in the menu`, the dot appeared on the menu-bar icon (the owner saw it; the status item's accessibility description read "Hark: update available"), the menu row opened Sparkle's window, "Install and Relaunch" relaunched it as 0.1.2 with both grants, and the dot was gone.
- Notarized dry run of the real thing: `NO_TAG=1 ALLOW_NO_NOTES=1 APPCAST_DIR=<scratch> ./scripts/release.sh` (no version argument, so no commit or tag) built 0.1.0 (1000) with the real feed and key; both notarization submissions were accepted, `stapler validate`, `spctl` (`source=Notarized Developer ID`) and `syspolicy_check distribution` passed, the appcast entry pointed at `https://github.com/tejgor/hark/releases/download/v0.1.0/Hark-0.1.0.dmg` and verified against the app's key, and the script printed the publishing steps. Repeated on top of the open-source changes (swift-tools 6.2, FluidAudio built without traits): same results, and the DMG is 16 MB instead of 23. A dry run uses a scratch `APPCAST_DIR` so its entry never reaches `dist/appcast`.
- Repeated with builds from the final tree and the delta withheld from the feed: the delta request got a 404, Sparkle fell back to the full DMG, logged `update 0.1.2 (1002) ready; installs when Hark quits`, installed it at quit and relaunched as 0.1.2 with both grants.
- The notarized dry-run DMG was then installed as the owner's everyday Hark (0.1.0, 1000). It launched with both grants and its first check of the real feed, which doesn't exist yet, logged `update failed (SUSparkleErrorDomain 2001)` and showed nothing: a scheduled check that fails stays quiet.
- Still not covered: the GitHub `releases/latest/download` redirect (the repo isn't public yet). Check it right after publishing the first release with step 4 of "Publishing an update", and check the first real update by updating an installed copy of the previous release.

**Verified on 17 Nov 2026**, with a local feed (see "Testing an update locally"):
- Release-channel builds 0.1.1 (1001), 0.1.2 (1002) and 0.1.3 (1003) went through `release.sh` with `SKIP_NOTARIZE=1`, signed with Apple Development and the hardened runtime.
- Silent path: 0.1.1, with automatic install on, checked at launch, downloaded the 1002←1001 delta, verified it, and installed it when quit. The relaunched copy logged `launched Hark 0.1.2 (1002) … accessibility granted, microphone granted`.
- Interactive path: a reinstalled 0.1.1 held 0.1.3 back to the menu row. "Check for updates…" brought Sparkle's window to the front, and "Install Update" then "Install and Relaunch" relaunched it as 0.1.3 (1003), with both grants intact.
- Not covered then: a Developer ID signed update (done on 7 Dec 2026, below).

## Feed URL

`SUFeedURL` in `Resources/Info.plist` is the one place the feed is set. Decided on 7 Dec 2026, before any copy with a feed had shipped:

```
https://github.com/tejgor/hark/releases/latest/download/appcast.xml
```

`appcast.xml` is attached to every GitHub release of `tejgor/hark`, next to that release's DMG, and GitHub redirects this URL to the copy on the release marked latest (drafts and prereleases never are). Sparkle follows the redirect. It needs no Pages setup and survives renaming the repo (GitHub redirects `github.com` URLs after a rename); it breaks if the GitHub account is renamed or the repo deleted.

**It never changes.** Every shipped copy checks the URL it was built with for as long as it's installed. A later build could carry a new URL, but older copies only reach it by updating through the old one.

What this means for releases:

- **The latest release must carry the newest `appcast.xml`.** A release published as latest without it (a quick test or beta upload, say) breaks update checks for everyone until it's fixed. Anything else goes out as a draft, a `--prerelease`, or with `--latest=false`.
- **Publish atomically:** push the tag, create the release as a draft with all its files, then publish it as latest (see "Publishing an update"), so the latest release never lacks the appcast or the DMG.
- **Tag first:** the release is created with `--verify-tag`, so it attaches to the pushed `vX.Y.Z`. Without it, GitHub would create the tag itself, at the default branch's head, when the draft is published.
- Downloads: the appcast points each version at `https://github.com/$RELEASES_REPO/releases/download/v<version>/` (`RELEASES_REPO=tejgor/hark` by default in `sparkle-appcast.sh`). `DOWNLOAD_URL_PREFIX` overrides this per release. Download URLs live in the appcast, not in the app, so they can change at any time.
- The feed must be HTTPS; `release.sh` rejects `http://` except for test builds.
- GitHub also attaches the source code archives to every release; Sparkle ignores them.

## Update signing key

Sparkle accepts an update only if it is signed with the EdDSA (ed25519) key whose public half is in the running app (`SUPublicEDKey`). The private key lives in the owner's login keychain, never in the repository. Set it up once:

1. Get Sparkle's tools (they come with the package): `swift package resolve`, then
   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```
   This creates the key in the login keychain (item "Private key for signing Sparkle updates", account `ed25519`) and prints the public key. If a key already exists, it prints that one instead.
2. Put the printed public key in `Resources/Info.plist` as `SUPublicEDKey` and commit it.
3. Back up the private key: `generate_keys -x hark-sparkle-key.txt`, put the file's contents in a password manager, and delete the file. If the key is lost, installed copies can never update again (their users have to download Hark again). If it leaks, anyone who can also serve the feed can push updates.
4. Check: `generate_keys -p` prints the same key as `SUPublicEDKey`. `release.sh` checks this before building.

Done on 7 Dec 2026: the public key is `ep65Xv2vqwPbgZEuo32FHZkO0PfjZBfDC55wxapG070=`, the private key is in the owner's login keychain (account `ed25519`) and backed up in their password manager. **Never change `SUPublicEDKey`**: every copy shipped with it accepts only updates signed by this key.

On another Mac, import the key with `generate_keys -f hark-sparkle-key.txt`. The first time `generate_appcast` or `sign_update` reads the key, macOS may ask for keychain access: "Always Allow". `SPARKLE_ACCOUNT` selects a key stored under another account name. `SPARKLE_KEY_FILE` uses a key file instead of the keychain, for tests only.

## Publishing an update

1. Write `release-notes/<version>.md` (Markdown, short) and commit it. It is embedded in the appcast and shown in Sparkle's update window. `ALLOW_NO_NOTES=1` releases without notes.
2. Run `./scripts/release.sh …` as in "Cutting a release". After the stapled DMG, it runs `scripts/sparkle-appcast.sh dist/Hark-<version>.dmg <version>`, which:
   - checks that the DMG's app has the expected version, a feed URL and a key matching the keychain,
   - copies the DMG and its notes into `dist/appcast/` (`APPCAST_DIR`). If that folder has no `appcast.xml`, it first downloads the live one from the feed URL so earlier entries are kept,
   - runs `generate_appcast`, which signs the DMG, makes deltas from earlier archives in the folder, adds the entry, keeps the newest three versions (older archives move to `old_updates/`), and signs the feed,
   - restores earlier entries' download URLs (`generate_appcast` would point every archive at this release's prefix) and re-signs the feed,
   - verifies the new entry's signature against the `SUPublicEDKey` inside the DMG's app, and the feed's signature.
3. `release.sh` ends by printing the publishing steps with the real file names. They are, in this order:

   ```bash
   git push origin main v<version>
   gh release create v<version> --repo tejgor/hark --verify-tag --draft --title "Hark <version>" \
     --notes-file release-notes/<version>.md dist/appcast/Hark-<version>.dmg [deltas] dist/appcast/appcast.xml
   gh release edit v<version> --repo tejgor/hark --draft=false --latest
   curl -fsSL https://github.com/tejgor/hark/releases/latest/download/appcast.xml \
     | grep -m2 -oE '<sparkle:(shortVersionString|version)>[^<]+'     # expect the new version and build
   ```

   The draft gets every file before it is published, so no client sees an appcast whose files aren't downloadable yet; `--latest` makes it the release the feed URL resolves to. Don't upload `old_updates/`.
4. Keep `dist/appcast/` (it is gitignored) for the next release: the earlier DMGs in it are what deltas are made from. If it's lost, the next release downloads the live appcast and just ships without deltas.

### Testing an update locally

No Developer ID or real key is needed. Use a throwaway key file and a local feed:

```bash
S=$(mktemp -d)
swift scripts/lib/ed25519.swift keygen $S/test.key > $S/test.pub    # prints the public key
source scripts/lib/sign.sh   # SIGN_ID by SHA-1 hash: a name can match two certificates
IFS=$'\t' read -r SIGN_ID _ < <(find_identity "Apple Development")
export SKIP_NOTARIZE=1 SIGN_ID \
  SPARKLE_FEED_URL=http://127.0.0.1:8765/appcast.xml SPARKLE_PUBLIC_KEY=$(cat $S/test.pub) \
  SPARKLE_KEY_FILE=$S/test.key APPCAST_DIR=$S/feed DOWNLOAD_URL_PREFIX=http://127.0.0.1:8765/
# release-notes/0.1.1.md and 0.1.2.md must exist (or ALLOW_NO_NOTES=1)
./scripts/release.sh 0.1.1 && cp dist/Hark-0.1.1.dmg $S/    # build 1001
./scripts/release.sh 0.1.2                                   # build 1002
python3 -m http.server 8765 --bind 127.0.0.1 --directory $S/feed
```

Install 0.1.1 from `$S/Hark-0.1.1.dmg` somewhere outside `/Applications`, quit any other `ai.hark.Hark`, and launch it. To make it check at launch, run `defaults write ai.hark.Hark SULastCheckTime -date "2020-01-01 00:00:00 +0000"` first; adding `defaults write ai.hark.Hark SUAutomaticallyUpdate -bool YES` tests the silent path. Each launch, the update steps and each quit are logged (see "Logs"): `tail ~/Library/Logs/Hark/Hark.log`.
Afterwards delete the `SU*` keys from the `ai.hark.Hark` defaults, delete the test DMGs and release notes, and unregister the test apps (`lsregister -u <path>`) so `open` and Spotlight don't find them.

### Verified (18 Nov 2026)

`NO_SPARKLE=1 NO_TAG=1 ./scripts/release.sh` produced `dist/Hark-0.1.0.dmg` (23 MB, build 26, Sparkle.framework inside): both notarization submissions were accepted with no issues, `stapler validate` and `spctl` (`source=Notarized Developer ID`) passed for the app and the DMG, and `syspolicy_check distribution` reported the app ready for distribution. Installed as a new user would: the old Hark quit, `tccutil reset All ai.hark.Hark`, the DMG given a browser quarantine flag, the app copied out of the mounted image (it kept the quarantine) and opened. Copying with `ditto` instead of a Finder drag made macOS run it from an App Translocation path (a quarantined app not moved by Finder is translocated, and a translocated app can't be updated in place); a Finder drag, which is what users do, doesn't, so the owner reinstalled that way. The owner confirmed the first launch, the Microphone and Accessibility prompts, the global hotkey, paste, transcription and the MLX cleanup all worked. Not covered: a fresh model download in the release build (the models already on disk are shared), and launching on macOS 15 (no such Mac; the back-deployed Swift library is bundled for it).

## Logs

Hark logs lifecycle events and timings, never transcript text.

- **`~/Library/Logs/Hark/Hark.log`** (Hark Dev: `~/Library/Logs/Hark Dev/Hark Dev.log`): one line per launch (app, version, build, commit, build date, macOS version, both grants), quit, permission change, and update step (found, waiting in the menu, installing, failed). Capped at 256 KB, keeping the newest half. Console.app lists it under Log Reports. This is what to ask a user for:

  ```
  2026-12-07T17:48:12Z launched Hark 0.1.0 (1000) · 48aa1c1 · built 7 Dec 2026 at 17:48 on macOS Version 26.6.2 (Build 25G83); accessibility granted, microphone granted
  2026-12-07T17:48:20Z quit
  ```

  A user can send it with `open -R ~/Library/Logs/Hark/Hark.log` (shows it in Finder). "missing" next to a grant after an update means macOS no longer matches the grant to the app's signature.
- **The unified log**, subsystem `ai.hark.Hark` for both channels (the line names the app): category `app` has the same lifecycle lines, category `timing` one line per dictation (stage timings in ms) and model loads.

  ```bash
  /usr/bin/log show --last 1h --predicate 'subsystem == "ai.hark.Hark"'                       # everything
  /usr/bin/log show --last 1d --predicate 'subsystem == "ai.hark.Hark" AND category == "app"'  # launches
  /usr/bin/log stream --predicate 'subsystem == "ai.hark.Hark"'                                # live
  ```

  Why `log show` returned nothing on 18 Nov 2026 (checked 7 Dec): the lines are logged at the default (notice) level with their values public, and they do reach the store, but (1) macOS keeps default-level lines only as long as its log store has room: on this Mac, about 19 hours, so a launch from days ago is gone; and (2) in a non-interactive zsh (a script, or an agent's shell) `log` is zsh's own builtin, which fails with "too many arguments". Interactive Terminal sessions on macOS disable that builtin, so the plain command works there. Hence the file above, and `/usr/bin/log` in scripts and docs. A user's own unified log can be collected with `sudo log collect --last 1d` if ever needed, but the file is usually enough.

## Local install

```bash
git pull && CHANNEL=release ./scripts/install.sh   # Hark, everyday use
git pull && ./scripts/install.sh                   # Hark Dev, trying changes
```

Builds the app, quits the running copy of that app (never the other one), replaces it in `/Applications` and relaunches it.

- **`CHANNEL=release`**: "Hark" (`ai.hark.Hark`), signed with the Developer ID certificate like a published release but not notarized (a copy built on this Mac isn't quarantined, so Gatekeeper doesn't check it). It has the same identity as a Hark installed from a release DMG, so the two replace each other without losing permissions, settings or history, and once updates are on it updates from the feed like any user's copy (only to a higher build number, so never to an older build).
- **Default (`dev`)**: "Hark Dev" (`ai.hark.Hark.dev`), signed with the Apple Development certificate, for trying changes before a release without touching the everyday Hark. It never updates itself.

Both keep their Accessibility and Microphone grants across rebuilds. If macOS's App Management protection stops the terminal from replacing an app it didn't install (e.g. one dragged in from a DMG), the script says so: move the app to the Trash in Finder and run it again.
