# Code signing shared by build-app.sh (dev builds) and release.sh. Source it:
#
#   source scripts/lib/sign.sh
#   sign_app build/Hark.app "Developer ID Application: ..." Resources/Hark.entitlements --timestamp
#
# Signs inside-out, deepest first, never with --deep (which signs everything
# with the app's entitlements and flags and is deprecated for distribution):
#
#   1. bundles nested in frameworks (*.xpc, *.app; e.g. Sparkle's XPC
#      services and Updater.app), deepest path first
#   2. loose Mach-O executables and dylibs inside Contents/Frameworks
#      (e.g. Sparkle's Autoupdate)
#   3. each framework in Contents/Frameworks
#   4. the app itself, with the entitlements
#
# Nested code keeps whatever entitlements its vendor gave it
# (--preserve-metadata=entitlements, as Sparkle's docs ask for Downloader.xpc)
# and never gets the app's. Everything gets the hardened runtime.
# Works with any identity: Developer ID, Apple Development, or "-" (ad hoc).
#
# Extra arguments go to every codesign call (release: --timestamp; dev:
# --timestamp=none, which is the default here if neither is given).

# Prints the SHA-1 hash, a tab and the name of the first valid code-signing
# identity whose name starts with $1. Scripts sign with the hash, not the name:
# Xcode can leave two certificates with the same name in the keychain, and
# codesign rejects an ambiguous name.
find_identity() {
  security find-identity -v -p codesigning 2>/dev/null |
    awk -F'"' -v p="$1" 'index($2, p) == 1 { split($1, a, " "); print a[2] "\t" $2; exit }'
}

# Prints the name of an identity given by hash or name (for messages and checks).
identity_name() {
  local name
  name="$(security find-identity -v -p codesigning 2>/dev/null |
    awk -F'"' -v id="$1" '{ split($1, a, " ") } a[2] == id || $2 == id { print $2; exit }')"
  echo "${name:-$1}"
}

# Prints the Mach-O files under a directory that a bundle signature doesn't
# cover by itself: everything outside nested *.app/*.xpc bundles except each
# framework's main binary (signed with the framework). Symlinks are skipped.
_nested_machos() {
  # Relative paths: the app's own path ends in .app, so "*.app/*" must only
  # look below the directory given.
  (cd "$1" && find . -type f ! -path "*.app/*" ! -path "*.xpc/*" -print0) |
    while IFS= read -r -d '' f; do
      f="$1/${f#./}"
      if [[ "$f" =~ /([^/]+)\.framework/(Versions/[^/]+/)?([^/]+)$ && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[3]}" ]]; then
        continue
      fi
      if file -b "$f" | grep -q "^Mach-O"; then printf '%s\n' "$f"; fi
    done
}

sign_app() {
  local app="$1" identity="$2" entitlements="$3"
  shift 3
  local extra=("$@")
  if [[ ! " ${extra[*]-} " =~ " --timestamp" ]]; then extra+=(--timestamp=none); fi
  local cs=(codesign --force --sign "$identity" --options runtime "${extra[@]}")
  local fw="$app/Contents/Frameworks"

  if [[ -d "$fw" ]]; then
    # 1. Nested bundles inside frameworks, deepest first (sort by depth).
    while IFS= read -r b; do
      [[ -n "$b" ]] || continue
      echo "    sign ${b#"$app"/}"
      "${cs[@]}" --preserve-metadata=entitlements "$b"
    done < <(find "$fw" -type d \( -name "*.xpc" -o -name "*.app" \) |
               awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2-)

    # 2. Loose executables and dylibs (e.g. Sparkle's Autoupdate).
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      echo "    sign ${f#"$app"/}"
      "${cs[@]}" --preserve-metadata=entitlements "$f"
    done < <(_nested_machos "$fw")

    # 3. Frameworks, deepest first.
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      echo "    sign ${f#"$app"/}"
      "${cs[@]}" "$f"
    done < <(find "$fw" -type d -name "*.framework" -prune |
               awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2-)
  fi

  # 4. The app, with our entitlements.
  echo "    sign $(basename "$app")"
  "${cs[@]}" --entitlements "$entitlements" "$app"
}
