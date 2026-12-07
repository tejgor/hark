#!/usr/bin/env bash
# Cuts a release: a Developer ID signed, notarized and stapled DMG in dist/.
#
#   ./scripts/release.sh 0.2.0    set the version to 0.2.0, then release it
#   ./scripts/release.sh patch    bump the version (or minor, major), then release
#   ./scripts/release.sh          release the version already in Info.plist again
#
# Steps: set the version in Resources/Info.plist and commit it ("Release
# vX.Y.Z") -> build the release channel (bundle ID ai.hark.Hark) -> sign
# inside-out with Developer ID, hardened runtime and a secure timestamp ->
# verify -> notarize and staple the app -> package the DMG -> sign, notarize
# and staple the DMG -> check both with Gatekeeper (spctl) -> tag vX.Y.Z.
# Nothing is pushed or published; the script ends with the exact commands
# (push the tag, create the GitHub release as a draft, publish it).
#
# One-time setup (Developer ID certificate, notarytool profile): see
# docs/distribution.md, "Owner setup".
#
# Environment:
#   SIGN_ID         signing identity, by SHA-1 hash or unique name (default: the first "Developer ID
#                   Application" certificate in the keychain)
#   NOTARY_PROFILE  notarytool keychain profile (default: hark-notary)
#   SKIP_NOTARIZE=1 build, sign and package only: no notarization, staple,
#                   Gatekeeper check, version commit or tag. Works with any
#                   identity (e.g. Apple Development) and a dirty tree, for
#                   testing.
#   NO_TAG=1        don't create the git tag. With no version argument there is
#                   no version commit either: a dry run that is notarized and
#                   signed into the appcast like a real release, but changes
#                   nothing in git (use a scratch APPCAST_DIR for it).
#
# Sparkle (after the DMG, see scripts/sparkle-appcast.sh): signs the DMG with
# the EdDSA update key and adds it to the appcast in dist/appcast, with
# release-notes/<version>.md as its notes, then prints what to upload where.
# Needs SUFeedURL and SUPublicEDKey in Resources/Info.plist and the private key
# in the keychain. Also passed through: SPARKLE_FEED_URL, SPARKLE_PUBLIC_KEY,
# SPARKLE_ACCOUNT, SPARKLE_KEY_FILE, APPCAST_DIR, RELEASES_REPO,
# DOWNLOAD_URL_PREFIX, ALLOW_NO_NOTES.
#   NO_SPARKLE=1    skip the Sparkle checks and appcast (e.g. before the feed URL
#                   is chosen). With an empty SUFeedURL the build's updater is off
#                   for good: its users only get new versions by downloading again.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/sign.sh
source scripts/lib/sparkle.sh

NOTARY_PROFILE="${NOTARY_PROFILE:-hark-notary}"
INFO="Resources/Info.plist"
ENTITLEMENTS="Resources/Hark.entitlements"
APP="build/Hark.app"
DIST="dist"
WORK="build/release"

die() { echo "error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

# --- Preconditions -------------------------------------------------------------

DIRTY="$(git status --porcelain)"
if [[ -n "$DIRTY" ]]; then
  if [[ -n "${SKIP_NOTARIZE:-}" ]]; then
    echo "warning: uncommitted changes; this test build is stamped with a '+' commit"
  else
    die "uncommitted changes. A release is built from a clean, committed tree."
  fi
fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$BRANCH" != "main" ]]; then
  echo "warning: releasing from '${BRANCH}', not main. Releases are tagged on main, the public history."
fi

if [[ -z "${SIGN_ID:-}" ]]; then
  IFS=$'\t' read -r SIGN_ID _ < <(find_identity "Developer ID Application") || true
  [[ -n "$SIGN_ID" ]] || die "no 'Developer ID Application' certificate in the keychain. See docs/distribution.md, \"Owner setup\" (or set SIGN_ID)."
fi
SIGN_NAME="$(identity_name "$SIGN_ID")"
if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  [[ "$SIGN_NAME" == "Developer ID Application"* ]] || die "notarization needs a Developer ID Application identity (SIGN_ID is '${SIGN_NAME}')."
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 ||
    die "notarytool profile '${NOTARY_PROFILE}' is missing or invalid. See docs/distribution.md, \"Owner setup\" (or set NOTARY_PROFILE)."
fi

# --- Version -------------------------------------------------------------------
# The marketing version (CFBundleShortVersionString) lives in one place,
# Resources/Info.plist. The build number (CFBundleVersion), which Sparkle
# compares, is derived from it by build-app.sh (x.y.z -> x*1000000 + y*1000 + z).

CURRENT="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO")"
[[ "$CURRENT" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || die "version in ${INFO} is not x.y.z: ${CURRENT}"
MAJOR="${BASH_REMATCH[1]}" MINOR="${BASH_REMATCH[2]}" PATCH="${BASH_REMATCH[3]}"
case "${1:-}" in
  "")    VERSION="$CURRENT" ;;
  major) VERSION="$((MAJOR + 1)).0.0" ;;
  minor) VERSION="${MAJOR}.$((MINOR + 1)).0" ;;
  patch) VERSION="${MAJOR}.${MINOR}.$((PATCH + 1))" ;;
  *)     VERSION="$1" ;;
esac
[[ "$VERSION" =~ ^[0-9]+\.[0-9]{1,3}\.[0-9]{1,3}$ ]] ||
  die "version must be x.y.z (y and z below 1000), major, minor or patch (got '${VERSION}')."
TAG="v${VERSION}"

if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  [[ "$(git rev-list -n 1 "$TAG")" == "$(git rev-parse HEAD)" ]] ||
    die "${TAG} is already tagged on another commit. Pick a new version (e.g. ./scripts/release.sh patch)."
fi

# --- Sparkle preconditions ------------------------------------------------------
# Checked before the build so a missing key or feed can't waste a notarization.
# A test build (SKIP_NOTARIZE) without them just skips the appcast.

FEED_URL="${SPARKLE_FEED_URL:-$(/usr/libexec/PlistBuddy -c "Print :SUFeedURL" "$INFO" 2>/dev/null || true)}"
PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$INFO" 2>/dev/null || true)}"
APPCAST=1
[[ -z "${NO_SPARKLE:-}" ]] || APPCAST=""
sparkle_missing() {
  if [[ -n "${SKIP_NOTARIZE:-}" ]]; then echo "warning: $*; skipping the Sparkle appcast"; APPCAST=""
  else die "$*"; fi
}
if [[ -n "${NO_SPARKLE:-}" ]]; then
  [[ -n "$FEED_URL" ]] || echo "warning: NO_SPARKLE with no SUFeedURL: copies of this build will never update themselves."
elif [[ -z "$FEED_URL" ]]; then
  sparkle_missing "SUFeedURL is empty in ${INFO}. Choose the final feed URL first: every release checks it for good (docs/distribution.md, \"Feed URL\")"
elif [[ -z "$PUBLIC_KEY" ]]; then
  sparkle_missing "SUPublicEDKey is empty in ${INFO} (docs/distribution.md, \"Update signing key\")"
elif ! sparkle_check_key "$PUBLIC_KEY"; then
  sparkle_missing "the Sparkle signing key is missing or doesn't match"
elif [[ ! -f "release-notes/${VERSION}.md" && -z "${ALLOW_NO_NOTES:-}" ]]; then
  sparkle_missing "no release notes at release-notes/${VERSION}.md (write them, or set ALLOW_NO_NOTES=1)"
fi
[[ "$FEED_URL" != http://* || -n "${SKIP_NOTARIZE:-}" ]] || die "the feed must be https: ${FEED_URL}"

if [[ "$VERSION" != "$CURRENT" && -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Setting the version to ${VERSION} (was ${CURRENT})..."
  # A line edit, not PlistBuddy, which would rewrite the whole file (comments, layout).
  sed -i '' "s|<key>CFBundleShortVersionString</key><string>[^<]*</string>|<key>CFBundleShortVersionString</key><string>${VERSION}</string>|" "$INFO"
  [[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO")" == "$VERSION" ]] ||
    die "couldn't set the version in ${INFO}"
  git commit -q -m "Release ${TAG}" -- "$INFO"
fi

# --- Build and sign ------------------------------------------------------------

step "Building Hark ${VERSION} (release channel)..."
CHANNEL=release SKIP_SIGN=1 HARK_VERSION="$VERSION" SPARKLE_FEED_URL="$FEED_URL" SPARKLE_PUBLIC_KEY="$PUBLIC_KEY" \
  ./scripts/build-app.sh
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"

step "Signing with ${SIGN_NAME} (inside-out, hardened runtime, timestamp)..."
sign_app "$APP" "$SIGN_ID" "$ENTITLEMENTS" --timestamp

step "Verifying the signature..."
codesign --verify --deep --strict --verbose=2 "$APP"
# (Captured first: grep -q exiting early would fail the pipe under pipefail.)
SIG="$(codesign -d --verbose=2 "$APP" 2>&1)"
[[ "$SIG" == *"flags=0x10000(runtime)"* ]] || die "the app is not signed with the hardened runtime"
ENTS="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
[[ "$ENTS" == *"com.apple.security.device.audio-input"* ]] || die "the app is missing the microphone entitlement"

# --- Notarize ------------------------------------------------------------------

# Submits a file and waits. On rejection prints Apple's log, which names each
# problem (unsigned code, missing timestamp or hardened runtime, ...).
notarize() {
  local file="$1" out id status
  out="$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)" || true
  id="$(plutil -extract id raw -o - - <<<"$out" 2>/dev/null || true)"
  status="$(plutil -extract status raw -o - - <<<"$out" 2>/dev/null || true)"
  echo "    submission ${id:-?}: ${status:-no status}"
  if [[ "$status" != "Accepted" ]]; then
    echo "$out" >&2
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    die "notarization of $(basename "$file") failed"
  fi
}

rm -rf "$WORK"; mkdir -p "$WORK" "$DIST"
if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  # The app is notarized on its own first so its ticket can be stapled to it
  # before it goes into the DMG: a copy dragged out of the DMG then opens
  # offline too.
  step "Notarizing the app (a few minutes)..."
  ditto -c -k --keepParent "$APP" "$WORK/Hark.zip"
  notarize "$WORK/Hark.zip"
  xcrun stapler staple -q "$APP"
  xcrun stapler validate -q "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

# --- DMG -----------------------------------------------------------------------

DMG="${DIST}/Hark-${VERSION}.dmg"
step "Packaging ${DMG}..."
mkdir -p "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Hark.app"
ln -s /Applications "$WORK/dmg/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "Hark" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$DMG"
codesign --force --sign "$SIGN_ID" --timestamp "$DMG"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarizing the DMG..."
  notarize "$DMG"
  xcrun stapler staple -q "$DMG"
  xcrun stapler validate -q "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

# --- post-release hooks (Sparkle appcast goes here) ----------------------------
# Available: $VERSION, $BUILD_NUMBER, $APP (signed, stapled app), $DMG (signed,
# stapled DMG).

# The stapled DMG is also the update archive: Sparkle downloads it, checks its
# EdDSA signature, mounts it and installs the app inside.
PUBLISH_STEPS="$WORK/publish-steps.txt"
if [[ -n "$APPCAST" ]]; then
  step "Adding ${VERSION} to the Sparkle appcast..."
  PUBLISH_STEPS_FILE="$PUBLISH_STEPS" ./scripts/sparkle-appcast.sh "$DMG" "$VERSION"
fi

# --- Tag -----------------------------------------------------------------------

if [[ -z "${SKIP_NOTARIZE:-}" && -z "${NO_TAG:-}" ]] && ! git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  git tag -a "$TAG" -m "Hark ${VERSION}"
  TAGGED=1
fi

echo
echo "==> Hark ${VERSION} (${BUILD_NUMBER}): ${DMG}"
echo "    $(du -h "$DMG" | cut -f1 | tr -d ' '), sha256 $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
if [[ -n "${SKIP_NOTARIZE:-}" ]]; then
  echo "    Not notarized (SKIP_NOTARIZE): Gatekeeper will block it on other Macs."
fi
if [[ -n "${TAGGED:-}" ]]; then
  echo "    Tagged ${TAG}."
fi
if [[ -f "$PUBLISH_STEPS" ]]; then
  echo
  cat "$PUBLISH_STEPS"
elif [[ -n "${TAGGED:-}" ]]; then
  echo "    Push with: git push origin ${BRANCH} ${TAG}"
fi
