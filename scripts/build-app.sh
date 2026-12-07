#!/usr/bin/env bash
# Builds Hark.app (Release configuration, Apple Silicon) into ./build.
# Needs Xcode 26+ (Swift 6.2) on an Apple Silicon Mac running macOS 15+.
#
#   CHANNEL=dev      (default) build/Hark Dev.app, bundle ID ai.hark.Hark.dev,
#                    signed with your Apple Development certificate. This is
#                    what scripts/install.sh installs.
#   CHANNEL=release  build/Hark.app, bundle ID ai.hark.Hark. Used by
#                    scripts/release.sh, which signs it with Developer ID.
#
# SIGN_ID=<identity> picks the certificate, by SHA-1 hash or unique name
# (SIGN_ID=- for ad hoc).
# SKIP_SIGN=1 leaves the app unsigned (release.sh signs it itself).
# HARK_VERSION=x.y.z and BUILD_NUMBER=n override the marketing version (else from
# Resources/Info.plist) and build number (else derived from the version, below).
# SPARKLE_FEED_URL / SPARKLE_PUBLIC_KEY override the update feed and key of a
# release build (else from Resources/Info.plist); for local update tests.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/sign.sh

CONFIG="${CONFIG:-Release}"
CHANNEL="${CHANNEL:-dev}"
DERIVED=".build/xcode"
PRODUCTS="$DERIVED/Build/Products/$CONFIG"
case "$CHANNEL" in
  dev)     APP_NAME="Hark Dev"; BUNDLE_ID="ai.hark.Hark.dev" ;;
  release) APP_NAME="Hark";     BUNDLE_ID="ai.hark.Hark" ;;
  *) echo "error: CHANNEL must be dev or release (got '${CHANNEL}')" >&2; exit 1 ;;
esac
APP="build/${APP_NAME}.app"
ENTITLEMENTS="Resources/Hark.entitlements"

# Xcode 26 ships the Metal compiler as a separate component; MLX needs it.
if ! xcrun metal --version >/dev/null 2>&1; then
  echo "==> Installing the Metal Toolchain (one-time, ~700 MB)..."
  xcodebuild -downloadComponent MetalToolchain
fi

echo "==> Building with xcodebuild (${CONFIG})..."
# xcodebuild (not `swift build`) so MLX's Metal shaders get compiled into a metallib.
# Coverage off: the scheme Xcode generates for the package otherwise builds
# with coverage instrumentation (-profile-generate), even in Release, which
# slows every function down. (-enableCodeCoverage NO is for test actions only.)
# Path remapping: MLX's C++ embeds each source file's absolute path (__FILE__)
# in the binary, which would ship this Mac's user name and folder layout.
# -ffile-prefix-map makes them relative to the repository. (The /Users/runner
# paths that remain come from a prebuilt library inside FluidAudio.)
# A release build must use exactly the dependency versions in Package.resolved:
# it fails rather than resolve different ones.
PREFIX_MAP="-ffile-prefix-map=${PWD}=."
RESOLUTION=()
if [[ "$CHANNEL" == release ]]; then RESOLUTION=(-disableAutomaticPackageResolution); fi
xcodebuild \
  -scheme Hark \
  -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" \
  -skipMacroValidation \
  -skipPackagePluginValidation \
  ${RESOLUTION[@]+"${RESOLUTION[@]}"} \
  ONLY_ACTIVE_ARCH=YES \
  CLANG_COVERAGE_MAPPING=NO \
  CLANG_ENABLE_CODE_COVERAGE=NO \
  "OTHER_CFLAGS=\$(inherited) ${PREFIX_MAP}" \
  "OTHER_CPLUSPLUSFLAGS=\$(inherited) ${PREFIX_MAP}" \
  build | (command -v xcbeautify >/dev/null && xcbeautify || grep -E "error:|warning: .*Hark/|BUILD (SUCCEEDED|FAILED)" || true)

echo "==> Assembling ${APP}..."
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Frameworks"
ditto "$PRODUCTS/Hark" "${APP}/Contents/MacOS/Hark"
cp Resources/Info.plist "${APP}/Contents/Info.plist"

# Stamp the build so the app can show which one is running (General, at the
# bottom): commit (with "+" if the tree had uncommitted changes) and build time.
# CFBundleShortVersionString (the marketing version) lives in
# Resources/Info.plist and is bumped by scripts/release.sh. CFBundleVersion,
# which Sparkle compares, is derived from it: x.y.z -> x*1000000 + y*1000 + z
# (0.2.0 -> 2000, 1.4.12 -> 1004012). It goes up with every release and doesn't
# depend on the git history (which was squashed when the repo went public).
# The channel sets the bundle ID and name.
PLIST="${APP}/Contents/Info.plist"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [[ "$COMMIT" != "unknown" && -n "$(git status --porcelain 2>/dev/null)" ]]; then COMMIT="${COMMIT}+"; fi
# HARK_VERSION and BUILD_NUMBER override both (to test updates without commits).
VERSION="${HARK_VERSION:-$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)}"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
  [[ "$VERSION" =~ ^([0-9]+)\.([0-9]{1,3})\.([0-9]{1,3})$ ]] ||
    { echo "error: version '${VERSION}' is not x.y.z with y and z below 1000" >&2; exit 1; }
  BUILD_NUMBER=$(( 10#${BASH_REMATCH[1]} * 1000000 + 10#${BASH_REMATCH[2]} * 1000 + 10#${BASH_REMATCH[3]} ))
fi
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleVersion ${BUILD_NUMBER}" \
  -c "Set :CFBundleShortVersionString ${VERSION}" \
  -c "Set :CFBundleIdentifier ${BUNDLE_ID}" \
  -c "Set :CFBundleName ${APP_NAME}" \
  -c "Set :CFBundleDisplayName ${APP_NAME}" \
  -c "Add :HarkBuildCommit string ${COMMIT}" \
  -c "Add :HarkBuildDate string $(date -u +"%Y-%m-%dT%H:%M:%SZ")" \
  "$PLIST"
# Sparkle (docs/distribution.md). A release checks the feed and trusts the key
# in Resources/Info.plist; SPARKLE_FEED_URL and SPARKLE_PUBLIC_KEY override them
# (local update tests). Dev builds get no feed, so they never update themselves
# from the release feed; scripts/install.sh is their update path.
if [[ "$CHANNEL" == release ]]; then
  if [[ -n "${SPARKLE_FEED_URL:-}" ]]; then /usr/libexec/PlistBuddy -c "Set :SUFeedURL ${SPARKLE_FEED_URL}" "$PLIST"; fi
  if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey ${SPARKLE_PUBLIC_KEY}" "$PLIST"; fi
else
  /usr/libexec/PlistBuddy -c "Delete :SUFeedURL" -c "Delete :SUPublicEDKey" \
    -c "Delete :SUEnableAutomaticChecks" "$PLIST"
fi
cp Resources/AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"  # regenerate with scripts/make-icon.sh

# SwiftPM resource bundles (MLX metallib, tokenizer data, ...).
shopt -s nullglob
# ditto, not cp: it keeps the symlinks inside versioned frameworks, which
# their signatures depend on.
for b in "$PRODUCTS"/*.bundle; do ditto "$b" "${APP}/Contents/Resources/$(basename "$b")"; done
# Dynamic frameworks from binary targets and packages, if any.
for f in "$PRODUCTS"/*.framework "$PRODUCTS"/PackageFrameworks/*.framework; do ditto "$f" "${APP}/Contents/Frameworks/$(basename "$f")"; done
install_name_tool -add_rpath "@executable_path/../Frameworks" "${APP}/Contents/MacOS/Hark" 2>/dev/null || true

# Swift back-deployment libraries (e.g. libswiftCompatibilitySpan.dylib, which
# Swift 6.2 links for Span). macOS 26 has them in /usr/lib/swift, macOS 15 does
# not, so without a copy in Frameworks the app fails to launch there. The
# binary's rpaths list /usr/lib/swift first, so the OS copy wins where it
# exists, as in an Xcode-built app.
SWIFT_LIBS="$(dirname "$(dirname "$(xcrun --find swift)")")/lib"
for lib in $(otool -L "${APP}/Contents/MacOS/Hark" | awk '/@rpath\/libswift.*\.dylib/ { sub("@rpath/", "", $1); print $1 }'); do
  src="$(ls "$SWIFT_LIBS"/swift-*/macosx/"$lib" 2>/dev/null | tail -1)"
  if [[ -z "$src" ]]; then echo "error: ${lib} is linked but not found in the toolchain" >&2; exit 1; fi
  ditto "$src" "${APP}/Contents/Frameworks/${lib}"
done

if [[ -n "${SKIP_SIGN:-}" ]]; then
  echo "==> Done (unsigned): ${APP}"
  exit 0
fi

# macOS ties the Accessibility and Microphone grants to the app's signature.
# An ad hoc signature changes on every build, so the grants are lost each time;
# a real certificate gives a stable identity and they survive rebuilds.
# Uses SIGN_ID if set, else the first Apple Development certificate in the
# keychain, else falls back to ad hoc (SIGN_ID=- forces ad hoc).
# Signed like a release (inside-out, hardened runtime, same entitlements), so
# a dev build hits the same runtime restrictions a release does.
if [[ -z "${SIGN_ID:-}" ]]; then
  IFS=$'\t' read -r SIGN_ID _ < <(find_identity "Apple Development") || true
fi
if [[ -n "${SIGN_ID}" && "${SIGN_ID}" != "-" ]]; then
  echo "==> Signing with $(identity_name "${SIGN_ID}") (${SIGN_ID})..."
else
  SIGN_ID="-"
  echo "==> Signing (ad hoc: no Apple Development certificate found, so macOS will ask for Accessibility again after each build)..."
fi
sign_app "${APP}" "${SIGN_ID}" "${ENTITLEMENTS}"

echo "==> Done: ${APP}"
echo "    Run: open \"${APP}\""
