# Hark

Hark turns your voice into clean text in any app. Everything runs privately on your Mac.

- **Dictate anywhere:** Hold fn/🌐 (or another key), talk, and let go—or double-tap for hands-free. Your clipboard is restored afterwards.
- **Automatic cleanup:** Removes "um", "uh", stutters, and self-corrections ("Tuesday, no wait, Wednesday" → "Wednesday"), fixes punctuation, and formats numbers, dates, and lists.
- **25 languages:** English and 24 other European languages with automatic language detection (Parakeet Ultra), plus faster English-only models.
- **Edit by voice:** Select text, hold Shift with your dictation key, and say what to change ("make this more polite"). With nothing selected, it writes what you ask for.
- **Tone per app:** More formal in Mail, casual in Slack and Messages, code-aware in editors and terminals.

## Install

Hark is free and open source. Download the latest `Hark-<version>.dmg` from [Releases](https://github.com/tejgor/hark/releases/latest), open it, and drag Hark to Applications. Requires an Apple Silicon Mac with macOS 15 or later (macOS 26 only for the optional Apple Intelligence cleanup model).

On first launch, Hark:

- asks for **Microphone** and **Accessibility** access (Accessibility is needed to notice the dictation key and to paste);
- downloads its speech model (~615 MB) and, in the background, a cleanup model (~335 MB).

Then hold fn/🌐 and talk. If you use fn, set System Settings › Keyboard › "Press 🌐 key to" › **Do Nothing**.

Hark checks for updates once a day; a new version waits in the menu until you install it, or installs itself if you turn that on in General. Speech models are fetched from a pinned commit into `~/Library/Application Support/Hark/Models/`, and cleanup models into `~/.cache/huggingface`.

## Privacy

- Audio is kept only while you hold the dictation key ("Keep microphone warm" leaves the microphone open between dictations but discards what it hears), transcribed on your Mac, and never written to disk or sent anywhere. Your history (text and timings, no audio) stays in `~/Library/Application Support/Hark` until you delete it.
- Hark connects to the internet for two things: downloading models from Hugging Face (when you first launch, or pick another model), and checking GitHub for updates. Neither sends your audio or text. There's no account, analytics or telemetry.

## Why this is fast

| Stage | Where it runs | Typical cost (M5 Pro) |
|---|---|---|
| Mic capture | AVAudioEngine tap, converted to 16 kHz mono in memory while you speak | 0 ms at key-up (no file I/O, no resampling) |
| Transcription | Speech model encoder on the Neural Engine, decoder on CPU | 23 ms (Phonon-2) to 54 ms (Parakeet Ultra) warm on short clips; up to a few hundred ms on long dictations |
| Rule cleanup | Swift regex pipeline | < 1 ms |
| LLM cleanup | MLX on the GPU, system prompt served from a cached KV prefix, only when needed | 0 ms for most dictations; 110 ms (Qwen3 0.6B) to 390 ms (4B) when the model runs |
| Insert | Clipboard paste + ⌘V, clipboard restored afterwards | a few ms to send; the target app then draws it |

In everyday use, key-up to text in the app is about 220 ms on that Mac (from Hark's own timing log), with transcription taking 50-350 ms of a dictation depending on the model and how long you spoke. Older or smaller chips are slower.

Design choices that matter:

- **Two models, two pieces of silicon.** The speech model sits on the ANE and the cleanup LLM on the GPU, so they never contend.
- **Phonon-2 Core ML, not the MLX build.** The Core ML package is ~3.5x faster than the MLX one on the same Mac, and it keeps the GPU free.
- **Warm everything at launch.** The speech model is compiled and run once at launch; the LLM generates one token at launch so its weights and kernels are hot.
- **Live preview for free.** Because the speech models are so fast, Hark just re-transcribes the whole utterance every 0.6 s while you talk and shows it in the HUD.
- **Clear self-corrections by rule.** "At nine, I mean ten" or "to accounting, no wait, to finance" are resolved deterministically before any model runs; a rule fires only when the words after the correction line up with words before it, so "I actually think" is left alone.
- **LLM only when it helps.** A router sends a transcript to the model only for self-corrections, leftover fillers, spoken lists, spoken punctuation, numbers in words, long run-ons, or email. Everything else is finished by the rules.
- **Prompt prefix caching.** The system prompt and its worked examples are run through the model once per tone/app and its KV cache reused, so each cleanup only processes the dictation itself. A guard rejects LLM output that looks like it answered or rewrote you instead of cleaning up, or that dropped words which were neither filler nor the mistaken half of a self-correction, and falls back to the rule-cleaned text. A 4 s timeout does the same.
- **Optional warm mic.** "Keep microphone warm" removes the ~50-150 ms audio engine start (Bluetooth headsets especially), at the cost of the orange mic indicator staying on.

## Models

Pick and manage both models in the Hark window › Models. Each row shows a speed meter (the reference number below, or the median of your own recent dictations once there are a few), size on disk, download progress, and a delete action. Speech models live in `~/Library/Application Support/Hark/Models/` (Hark's own copies, never another app's), cleanup models in the Hugging Face cache.

Speech to text, all on the Neural Engine. Median warm transcription over 1.5 s, 6 s and 12 s clips on an M5 Pro:

| Model | Languages | Download | Time |
|---|---|---|---|
| Phonon-2 | English | 330 MB | 23 ms |
| Parakeet TDT-CTC 110M | English | 320 MB | 23 ms |
| Parakeet TDT 0.6B v2 | English | 450 MB | 47 ms |
| Parakeet TDT 0.6B v3 | 25 languages | 470 MB | 51 ms |
| Parakeet Ultra (default) | 25 languages | 615 MB | 54 ms |

Cleanup LLM, one warm cleanup pass on an M5 Pro (most dictations skip the LLM):

| Model | Download | Median | Notes |
|---|---|---|---|
| Qwen3 0.6B 4-bit (default) | 335 MB | 110 ms | cleans up as well as 1.7B |
| Qwen3 1.7B 4-bit | 940 MB | 170 ms | no better at cleanup, much better at commands |
| Qwen3 4B 4-bit | 2.15 GB | 390 ms | makes the most edits (51 of 62 test dictations pass, 0.6B 43); up to ~1.7 s on long dictations |

Re-measure on your Mac from a terminal:

```bash
"/Applications/Hark Dev.app/Contents/MacOS/Hark" --asr parakeetV2 clip1.wav clip2.wav   # speech model timing
"/Applications/Hark Dev.app/Contents/MacOS/Hark" --cases scripts/probes/cleanup.json --model mlx-community/Qwen3-1.7B-4bit --repeat 3   # cleanup timing and quality
"/Applications/Hark Dev.app/Contents/MacOS/Hark" --models [--delete <id>]   # list / delete downloads
"/Applications/Hark Dev.app/Contents/MacOS/Hark" --snapshot <dir> [filter]   # render every UI surface to PNGs (light and dark, sample data)
```

## Memory

The two loaded rows were measured (`footprint`, M5 Pro); the idle row is an estimate:

| State | Footprint |
|---|---|
| Idle, LLM unloaded (after 5 min, configurable) | ~0.3 GB (speech model only) |
| LLM loaded (Qwen3 0.6B 4-bit) | ~0.5 GB |
| Same with Qwen3 1.7B | ~1.3 GB |

- The LLM is unloaded after idle and reloaded on key-down, while you are still speaking, so the reload is hidden.
- MLX's freed-buffer pool is capped at 64 MB (`Memory.cacheLimit`) and cleared on unload.
- A minute of audio is ~4 MB.

## Features

- **Push-to-talk** on fn/🌐, Right ⌥, Right ⌘, Right ⌃ or any single key you record (General → Custom). **Double-tap** for hands-free, tap again to finish. **Esc** cancels.
- **Paste into any app**, with your clipboard put back afterwards (marked transient so clipboard managers skip it).
- **Auto cleanup:** removes um/uh, stutters, false starts and self-corrections ("Tuesday, no wait, Wednesday"), fixes punctuation, formats numbers, dates and lists.
- **Voice commands:** "new line", "new paragraph", "scratch that".
- **Command mode:** select text, hold ⇧ Shift + your key, say "make this more polite" or "turn this into bullet points". With nothing selected, it writes what you ask for.
- **Per-app tone:** formal in Mail, casual in Slack, very casual in Messages, code-aware in Xcode/VS Code/Cursor/terminals. Editable.
- **Personal dictionary:** correct spellings plus "heard as" variants ("cooper netties" -> Kubernetes). Also fed to the LLM as spelling hints.
- **Snippets:** say "my calendar link" and get the URL.
- **History** with search, raw vs cleaned text, per-stage timings, and stats (words, wpm, time saved).
- **Transcribe a file** (audio or video) from the menu bar; text is copied and saved next to the file.
- **Model manager** (Hark window › Models): switch speech and cleanup models, see each one's expected speed (reference numbers plus the median measured on your Mac), size on disk, download progress, and delete downloads.
- Live transcript HUD, mic picker, start/stop sounds, launch at login.

## Build from source

Requirements: Apple Silicon Mac, macOS 15+, Xcode 26+.

```bash
git clone https://github.com/tejgor/hark && cd hark
./scripts/install.sh   # builds "Hark Dev", installs it in /Applications and launches it
```

Run it again after `git pull` to update; the bottom of General shows which build is running. To build without installing, use `./scripts/build-app.sh` and `open "build/Hark Dev.app"`. `swift build` is enough for compile checks, but dictation needs the xcodebuild build, which compiles MLX's Metal shaders.

- **Hark Dev** (`ai.hark.Hark.dev`) is a separate app from a released Hark: its own permissions, settings and history, sharing the downloaded models, and it never updates itself. Run one at a time, since both react to the dictation key.
- **Signing and permissions.** macOS ties the Accessibility and Microphone grants to the app's signature. The build script signs with the first Apple Development certificate in your keychain (`SIGN_ID` picks another), so the grants survive rebuilds. Without one it signs ad hoc, which changes on every build, so macOS asks for Accessibility again each time (remove the old entry in System Settings › Privacy & Security › Accessibility). Signing into Xcode with any Apple ID gives you a free Apple Development certificate.
- **Release builds** (`CHANNEL=release`, `./scripts/release.sh`) need a Developer ID certificate and notarization credentials; see [docs/distribution.md](docs/distribution.md). You don't need them to build or contribute.

## Tests

The cleanup rules, prompts, output guard and settings live in the `HarkCore` target, which has no Apple-only dependencies:

```bash
swift test --filter HarkCoreTests
```

## Layout

```
Sources/HarkCore/      rules, prompts, output guard, settings, history models (pure Swift)
Sources/Hark/App/      app entry, DictationController (the pipeline)
Sources/Hark/Audio/    AVAudioEngine capture, mic list
Sources/Hark/ASR/      speech engines (Phonon-2 via PhononCoreML, Parakeet family via FluidAudio) + downloader
Sources/Hark/Cleanup/  MLX and Apple Foundation Models backends
Sources/Hark/Input/    global hotkey (CGEventTap)
Sources/Hark/Output/   paste + selection capture
Sources/Hark/UI/       menu bar popover, HUD, main window (Design/ tokens and components, Window/ shell, Pages/)
```

## Contributing and support

Bug reports and ideas: [open an issue](https://github.com/tejgor/hark/issues) (include the build line from the bottom of General and your macOS version). Security issues: see [SECURITY.md](SECURITY.md). Building, testing and pull requests: [CONTRIBUTING.md](CONTRIBUTING.md), and [CLAUDE.md](CLAUDE.md) for a map of the code. What's left before 1.0: [docs/public-release.md](docs/public-release.md).

## Licence and credits

Hark is released under the [MIT licence](LICENSE).

The models are downloaded at runtime, not shipped with Hark. Phonon-2 (Fermion Research) and the Parakeet models (NVIDIA; Parakeet Ultra by Moondream; Core ML conversions by Fluid Inference) are [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); Qwen3 (Alibaba Cloud) is Apache 2.0. The libraries and fonts Hark ships with (MLX, FluidAudio, phonon-coreml, Sparkle, Hugging Face's Swift packages and others; Fraunces and Plus Jakarta Sans) are credited, with their licence texts, in the app under General › Acknowledgements.
