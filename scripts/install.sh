#!/usr/bin/env bash
# Builds Hark and installs it into /Applications, replacing the running copy.
# This is the whole update flow for a Mac that builds Hark from source:
#
#   git pull && ./scripts/install.sh                   # Hark Dev, for trying changes
#   git pull && CHANNEL=release ./scripts/install.sh   # Hark, for everyday use
#
#   CHANNEL=dev      (default) "Hark Dev" (ai.hark.Hark.dev) in /Applications/Hark Dev.app,
#                    signed with your Apple Development certificate, never updates itself.
#   CHANNEL=release  "Hark" (ai.hark.Hark) in /Applications/Hark.app, signed with your
#                    Developer ID like a published release (not notarized: a copy built
#                    on this Mac isn't quarantined, so Gatekeeper doesn't check it). It
#                    shares its identity, and so its permissions, settings and history,
#                    with a Hark installed from a release DMG, and updates from the
#                    release feed like any user's copy once updates are on.
#
# The two apps can both be installed. They have separate permissions, settings
# and history and share the downloaded models; only one should run at a time,
# since both react to the dictation key.
#
# The old copy keeps running while the new one builds; it is quit (cleanly, so
# it can finish what it is doing) only once the new build is ready, then the
# new one is launched. Settings, history, models and the Accessibility and
# Microphone grants all carry over.
#
# DEST=<path>/<name>.app installs elsewhere. NO_LAUNCH=1 skips the relaunch.
# SIGN_ID overrides the certificate (by SHA-1 hash or unique name).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/sign.sh

CHANNEL="${CHANNEL:-dev}"
case "$CHANNEL" in
  dev)
    APP_NAME="Hark Dev"; BUNDLE_ID="ai.hark.Hark.dev" ;;
  release)
    APP_NAME="Hark"; BUNDLE_ID="ai.hark.Hark"
    if [[ -z "${SIGN_ID:-}" ]]; then
      IFS=$'\t' read -r SIGN_ID _ < <(find_identity "Developer ID Application") || true
    fi
    if [[ -z "${SIGN_ID:-}" ]]; then
      echo "error: no 'Developer ID Application' certificate in the keychain (see docs/distribution.md, \"Owner setup\")." >&2
      exit 1
    fi
    export SIGN_ID ;;
  *) echo "error: CHANNEL must be dev or release (got '${CHANNEL}')" >&2; exit 1 ;;
esac
BUILT="build/${APP_NAME}.app"
DEST="${DEST:-/Applications/${APP_NAME}.app}"
DEST_DIR="$(dirname "$DEST")"

if [[ ! -d "$DEST_DIR" || ! -w "$DEST_DIR" ]]; then
  echo "error: cannot write to ${DEST_DIR}. Set DEST=<path>/${APP_NAME}.app to install somewhere else." >&2
  exit 1
fi

CHANNEL="$CHANNEL" ./scripts/build-app.sh

# Matches only this channel's app ("Hark.app" never matches "Hark Dev.app").
PATTERN="${APP_NAME}\.app/Contents/MacOS/Hark"
is_running() { pgrep -f "$PATTERN" >/dev/null 2>&1; }

if is_running; then
  echo "==> Quitting the running ${APP_NAME}..."
  # A normal quit first, so Hark can restore muted audio and save its state.
  osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do is_running || break; sleep 0.1; done
  if is_running; then
    pkill -f "$PATTERN" || true
    for _ in $(seq 1 20); do is_running || break; sleep 0.1; done
  fi
fi

echo "==> Installing to ${DEST}..."
if ! rm -rf "$DEST" 2>/dev/null; then
  # macOS's App Management protection can stop a terminal from changing an app
  # it didn't install (e.g. one dragged in from a DMG).
  echo "error: macOS didn't let this terminal replace ${DEST}." >&2
  echo "       Move it to the Trash in Finder (or allow the terminal under System Settings ›" >&2
  echo "       Privacy & Security › App Management), then run this again." >&2
  exit 1
fi
# ditto keeps the signature and extended attributes intact.
ditto "$BUILT" "$DEST"
# One copy only, so Spotlight and `open` can never launch a stale build.
rm -rf "$BUILT"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")"
COMMIT="$(/usr/libexec/PlistBuddy -c "Print :HarkBuildCommit" "$DEST/Contents/Info.plist" 2>/dev/null || echo unknown)"
echo "==> Installed ${APP_NAME} ${VERSION} (${COMMIT})"

if [[ -z "${NO_LAUNCH:-}" ]]; then
  open "$DEST"
fi
