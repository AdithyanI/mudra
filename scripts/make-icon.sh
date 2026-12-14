#!/usr/bin/env bash
# Regenerates Resources/AppIcon-1024.png and Resources/AppIcon.icns from
# scripts/make-icon.swift. Run it after changing the drawing; both are tracked.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

swift scripts/make-icon.swift Resources
set=build/AppIcon.iconset
rm -rf build/AppIcon.iconset
mkdir -p "$set"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon-1024.png --out "$set/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" Resources/AppIcon-1024.png --out "$set/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o Resources/AppIcon.icns
rm -rf build/AppIcon.iconset
