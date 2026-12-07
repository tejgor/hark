# Security

Hark runs with Microphone and Accessibility access, pastes into other apps and updates itself, so security reports are very welcome.

## Reporting a vulnerability

Please report it privately through GitHub: [Report a vulnerability](https://github.com/tejgor/hark/security/advisories/new) (the repository's Security tab). Don't open a public issue for it.

Include what you found, how to reproduce it, the Hark version (the build line at the bottom of General) and your macOS version. You'll get a reply as soon as possible, and a fix goes out as a normal update.

## What's in scope

- Anything that lets another app or a web page use Hark's Microphone or Accessibility access, or read what you dictate.
- Updates: anything that gets Hark to install an update not signed with its update key, or that gets around the Developer ID signature or notarization.
- Model downloads: anything that gets Hark to load model files other than the ones it asks for (every suggested model comes from a pinned commit; Phonon-2's files are also checked against checksums built into the app).
- Audio or text leaving the Mac. Apart from model downloads (Hugging Face) and update checks (GitHub), Hark makes no network requests.

Only the latest release gets fixes.
