#!/usr/bin/env bash
# Adds a release to the Sparkle appcast: signs the update archive with the
# EdDSA key and updates appcast.xml in a local folder, ready to upload.
# release.sh runs it on the stapled DMG; it can also be run by hand:
#
#   scripts/sparkle-appcast.sh dist/Hark-0.2.0.dmg 0.2.0
#
# Inputs (environment, all optional):
#   APPCAST_DIR          local appcast folder, kept between releases (default dist/appcast).
#                        If it has no appcast.xml yet, the live one is downloaded from the
#                        app's SUFeedURL first, so earlier entries are kept.
#   RELEASES_REPO        public GitHub repo whose Releases host the archives and the
#                        appcast (default tejgor/hark, the source repo itself).
#   DOWNLOAD_URL_PREFIX  where this version's files will be downloadable (default
#                        https://github.com/$RELEASES_REPO/releases/download/v$VERSION/).
#   SPARKLE_ACCOUNT      keychain account of the private EdDSA key (default ed25519,
#                        generate_keys' default).
#   SPARKLE_KEY_FILE     use this private key file instead of the keychain (local tests).
#   ALLOW_NO_NOTES=1     publish without release-notes/<version>.md.
#   PUBLISH_STEPS_FILE   write the publishing steps there instead of printing them
#                        (release.sh prints them last, after tagging).
#
# Release notes: release-notes/<version>.md (Markdown), embedded in the appcast
# entry and shown in Sparkle's update window.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHIVE="${1:?usage: sparkle-appcast.sh <archive.dmg|.zip> <version>}"
VERSION="${2:?usage: sparkle-appcast.sh <archive.dmg|.zip> <version>}"
APPCAST_DIR="${APPCAST_DIR:-dist/appcast}"
RELEASES_REPO="${RELEASES_REPO:-tejgor/hark}"
DOWNLOAD_URL_PREFIX="${DOWNLOAD_URL_PREFIX:-https://github.com/${RELEASES_REPO}/releases/download/v${VERSION}/}"
[[ "$DOWNLOAD_URL_PREFIX" == */ ]] || DOWNLOAD_URL_PREFIX="${DOWNLOAD_URL_PREFIX}/"
NOTES="release-notes/${VERSION}.md"
NAME="$(basename "$ARCHIVE")"
BASE="${NAME%.*}"

die() { echo "error: $*" >&2; exit 1; }
[[ -f "$ARCHIVE" ]] || die "no archive at ${ARCHIVE}"

source scripts/lib/sparkle.sh
SPARKLE_BIN="$(sparkle_bin)"
KEY_ARGS=()
while IFS= read -r a; do KEY_ARGS+=("$a"); done < <(sparkle_key_args)

# --- What the archive contains -------------------------------------------------
WORK="$(mktemp -d)"
MOUNT=""
cleanup() {
  [[ -n "$MOUNT" ]] && hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

case "$NAME" in
  *.dmg)
    MOUNT="$WORK/mnt"; mkdir "$MOUNT"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$ARCHIVE"
    APP_DIR="$(find "$MOUNT" -maxdepth 1 -name '*.app' -print -quit)";;
  *.zip)
    ditto -x -k "$ARCHIVE" "$WORK/zip"
    APP_DIR="$(find "$WORK/zip" -maxdepth 1 -name '*.app' -print -quit)";;
  *) die "unsupported archive ${NAME} (use .dmg or .zip)";;
esac
[[ -n "$APP_DIR" ]] || die "no .app inside ${NAME}"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP_DIR/Contents/Info.plist" 2>/dev/null || true; }
APP_VERSION="$(plist CFBundleShortVersionString)"
APP_BUILD="$(plist CFBundleVersion)"
FEED_URL="$(plist SUFeedURL)"
PUBLIC_KEY="$(plist SUPublicEDKey)"
BUNDLE_ID="$(plist CFBundleIdentifier)"

[[ "$APP_VERSION" == "$VERSION" ]] || die "${NAME} contains version ${APP_VERSION}, not ${VERSION}"
[[ "$BUNDLE_ID" != *.dev ]] || die "${NAME} is a dev build (${BUNDLE_ID}); dev builds don't update"
[[ -n "$FEED_URL" ]] || die "the app has no SUFeedURL; set it in Resources/Info.plist (see docs/distribution.md)"
[[ -n "$PUBLIC_KEY" ]] || die "the app has no SUPublicEDKey; run generate_keys and add it to Resources/Info.plist (see docs/distribution.md)"
sparkle_check_key "$PUBLIC_KEY" || exit 1

# --- Assemble the appcast folder -----------------------------------------------
mkdir -p "$APPCAST_DIR"
if [[ ! -f "$APPCAST_DIR/appcast.xml" ]]; then
  # Start from what users see now, so the earlier entries stay in the feed.
  if curl -fsSL --max-time 20 "$FEED_URL" -o "$WORK/appcast.xml" 2>/dev/null; then
    cp "$WORK/appcast.xml" "$APPCAST_DIR/appcast.xml"
    echo "==> Started from the live appcast at ${FEED_URL}"
  else
    echo "==> No appcast at ${FEED_URL} yet; starting a new one"
  fi
fi

if [[ -f "$NOTES" ]]; then
  cp "$NOTES" "$APPCAST_DIR/${BASE}.md"
elif [[ -z "${ALLOW_NO_NOTES:-}" ]]; then
  die "no release notes at ${NOTES} (write them, or set ALLOW_NO_NOTES=1)"
fi

[[ "$(cd "$(dirname "$ARCHIVE")" && pwd)" == "$(cd "$APPCAST_DIR" && pwd)" ]] || cp "$ARCHIVE" "$APPCAST_DIR/$NAME"

BEFORE="$(cd "$APPCAST_DIR" && ls -1 | sort)"
[[ -f "$APPCAST_DIR/appcast.xml" ]] && cp "$APPCAST_DIR/appcast.xml" "$WORK/previous.xml"
echo "==> Signing ${NAME} and updating ${APPCAST_DIR}/appcast.xml..."
"$SPARKLE_BIN/generate_appcast" "${KEY_ARGS[@]}" \
  --download-url-prefix "$DOWNLOAD_URL_PREFIX" \
  --embed-release-notes \
  "$APPCAST_DIR"

# generate_appcast points every archive in the folder at this run's prefix,
# but each GitHub release has its own (.../download/v<version>/). Put back the
# URL each existing file had, then re-sign the feed (the files' own signatures
# don't cover their URLs).
if [[ -f "$WORK/previous.xml" ]]; then
  RESTORED="$(python3 -I - "$WORK/previous.xml" "$APPCAST_DIR/appcast.xml" <<'PY'
import re, sys
old, new = sys.argv[1], sys.argv[2]
urls = {}
for url in re.findall(r'<enclosure url="([^"]+)"', open(old).read()):
    urls[url.rsplit("/", 1)[-1]] = url
text = open(new).read()
count = 0
def fix(m):
    global count
    name = m.group(1).rsplit("/", 1)[-1]
    if name in urls and urls[name] != m.group(1):
        count += 1
        return '<enclosure url="%s"' % urls[name]
    return m.group(0)
text = re.sub(r'<enclosure url="([^"]+)"', fix, text)
open(new, "w").write(text)
print(count)
PY
)"
  if [[ "$RESTORED" != 0 ]]; then
    "$SPARKLE_BIN/sign_update" "${KEY_ARGS[@]}" "$APPCAST_DIR/appcast.xml" >/dev/null
    echo "==> Kept the download URLs of ${RESTORED} earlier file(s) and re-signed the feed"
  fi
fi
"$SPARKLE_BIN/sign_update" --verify "${KEY_ARGS[@]}" "$APPCAST_DIR/appcast.xml" >/dev/null \
  || die "appcast.xml's signature doesn't verify"
AFTER="$(cd "$APPCAST_DIR" && ls -1 | sort)"
NEW_DELTAS="$(comm -13 <(echo "$BEFORE") <(echo "$AFTER") | grep '\.delta$' || true)"

# --- Check the new entry against the app's own key -------------------------------
# A wrong key or URL here would leave every installed copy unable to update.
read -r ENTRY_URL ENTRY_SIG < <(python3 -I - "$APPCAST_DIR/appcast.xml" "$APP_BUILD" <<'PY'
import sys, xml.etree.ElementTree as ET
SP = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
path, build = sys.argv[1], sys.argv[2]
for item in ET.parse(path).getroot().iter("item"):
    if (item.findtext(SP + "version") or "") == build:
        enc = item.find("enclosure")
        print(enc.get("url"), enc.get(SP + "edSignature"))
        sys.exit(0)
sys.exit("no appcast item for build " + build)
PY
)
[[ "$ENTRY_URL" == "${DOWNLOAD_URL_PREFIX}${NAME}" ]] || die "appcast URL is ${ENTRY_URL}, expected ${DOWNLOAD_URL_PREFIX}${NAME}"
swift scripts/lib/ed25519.swift verify "$APPCAST_DIR/$NAME" "$ENTRY_SIG" "$PUBLIC_KEY" \
  || die "the archive's signature doesn't match the app's SUPublicEDKey: wrong signing key?"
echo "==> Verified: ${NAME} is signed with the key in the app (build ${APP_BUILD})"

# --- What to upload ------------------------------------------------------------
# The feed is https://github.com/<repo>/releases/latest/download/appcast.xml:
# appcast.xml is attached to every release, next to its DMG, and GitHub
# redirects that URL to the copy on the release marked "latest". So:
# - the tag is pushed first and the release created with --verify-tag (else
#   GitHub would create the tag itself, at the default branch's head);
# - the release is created as a draft with all its files and published in one
#   step, marked latest: no client ever sees an appcast entry whose files
#   aren't downloadable, and the latest release always carries the newest
#   appcast.
FILES="${APPCAST_DIR}/${NAME}"
for d in $NEW_DELTAS; do FILES="${FILES} ${APPCAST_DIR}/${d}"; done
FILES="${FILES} ${APPCAST_DIR}/appcast.xml"
if [[ -f "$NOTES" ]]; then NOTES_ARG="--notes-file ${NOTES}"; else NOTES_ARG="--notes ''"; fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
TAG_NOTE=""
# (release.sh tags after this script runs, so it only applies when run by hand.)
if [[ -z "${PUBLISH_STEPS_FILE:-}" ]] && ! git rev-parse -q --verify "refs/tags/v${VERSION}" >/dev/null; then
  TAG_NOTE="  (v${VERSION} isn't tagged in this checkout yet: tag the release commit first)"
fi
publish_steps() {
  cat <<EOF
==> Publish Hark ${VERSION} on ${RELEASES_REPO} (in this order):
  1. Push the release commit and its tag:${TAG_NOTE}
       git push origin ${BRANCH} v${VERSION}
  2. Create the release as a draft with every file:
       gh release create v${VERSION} --repo ${RELEASES_REPO} --verify-tag --draft \\
         --title "Hark ${VERSION}" ${NOTES_ARG} \\
         ${FILES}
  3. Publish it as the latest release (the feed is whatever the latest release carries):
       gh release edit v${VERSION} --repo ${RELEASES_REPO} --draft=false --latest
  4. Check what the feed serves now (expect ${VERSION}, build ${APP_BUILD}):
       curl -fsSL ${FEED_URL} | grep -m2 -oE '<sparkle:(shortVersionString|version)>[^<]+'
       curl -fsIL -o /dev/null -w '%{http_code} %{url_effective}\n' ${DOWNLOAD_URL_PREFIX}${NAME}

  Every published, non-prerelease release must carry appcast.xml: anything else
  (a test, a beta) goes out as a draft, a --prerelease or with --latest=false.
  Keep ${APPCAST_DIR} for the next release (its DMGs are what deltas are made
  from); don't upload old_updates/.
EOF
}
if [[ -n "${PUBLISH_STEPS_FILE:-}" ]]; then
  publish_steps > "$PUBLISH_STEPS_FILE"
else
  echo; publish_steps
fi
