#!/usr/bin/env bash
# Regenerates Resources/AppIcon.icns from design/AppIcon.svg.
# Run after editing the SVG; build-app.sh just copies the committed .icns.
set -euo pipefail
cd "$(dirname "$0")/.."

SVG="design/AppIcon.svg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

xcrun swiftc -O scripts/render-svg.swift -o "$WORK/render-svg"
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
  "$WORK/render-svg" "$SVG" "$SET/icon_${size}x${size}.png" "$size"
  "$WORK/render-svg" "$SVG" "$SET/icon_${size}x${size}@2x.png" "$((size * 2))"
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "==> Wrote Resources/AppIcon.icns"
