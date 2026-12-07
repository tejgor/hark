# Sparkle helpers shared by release.sh and sparkle-appcast.sh. Source it:
#
#   source scripts/lib/sparkle.sh
#   bin="$(sparkle_bin)"                      # generate_keys, sign_update, generate_appcast
#   sparkle_check_key "$PUBLIC_KEY"           # the private key exists and matches it
#
# Signing key: the private EdDSA key lives in the login keychain, under the
# account SPARKLE_ACCOUNT (default "ed25519", generate_keys' default), or in a
# file named by SPARKLE_KEY_FILE (local tests). See docs/distribution.md.

# Prints the directory with Sparkle's command-line tools: the ones shipped in
# the package artifact, so they always match the embedded framework.
sparkle_bin() {
  local d
  for d in .build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin .build/artifacts/sparkle/Sparkle/bin; do
    if [[ -x "$d/generate_appcast" ]]; then echo "$d"; return 0; fi
  done
  swift package resolve >/dev/null 2>&1 || true
  d=.build/artifacts/sparkle/Sparkle/bin
  if [[ -x "$d/generate_appcast" ]]; then echo "$d"; return 0; fi
  echo "error: Sparkle's tools not found (run: swift package resolve)" >&2
  return 1
}

# The arguments that point Sparkle's tools at the private key.
sparkle_key_args() {
  if [[ -n "${SPARKLE_KEY_FILE:-}" ]]; then
    printf '%s\n' --ed-key-file "$SPARKLE_KEY_FILE"
  else
    printf '%s\n' --account "${SPARKLE_ACCOUNT:-ed25519}"
  fi
}

# Fails unless the keychain's private key belongs to the given public key (the
# app's SUPublicEDKey). Catches a missing or different key before a release is
# built and notarized. With SPARKLE_KEY_FILE there is nothing to look up; the
# appcast step verifies the signature against the app's key instead.
sparkle_check_key() {
  local expected="$1" bin actual
  [[ -z "${SPARKLE_KEY_FILE:-}" ]] || return 0
  bin="$(sparkle_bin)" || return 1
  actual="$("$bin/generate_keys" --account "${SPARKLE_ACCOUNT:-ed25519}" -p 2>/dev/null | tail -1 | tr -d '[:space:]')" || true
  if [[ -z "$actual" ]]; then
    echo "error: no Sparkle signing key in the keychain (account '${SPARKLE_ACCOUNT:-ed25519}'). See docs/distribution.md, \"Update signing key\"." >&2
    return 1
  fi
  if [[ "$actual" != "$expected" ]]; then
    echo "error: the keychain's Sparkle key (public ${actual}) doesn't match SUPublicEDKey (${expected})." >&2
    echo "       Shipped copies only accept updates signed with their key; don't change it." >&2
    return 1
  fi
}
