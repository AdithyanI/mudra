#!/usr/bin/env bash
# Builds build/Mudra.app. macOS ties the camera and Accessibility permissions
# to the signature, so the app is signed with a Developer ID when this Mac is
# set up for it (scripts/signing.sh): every build is then the same app to
# macOS and nothing is asked again. Otherwise the signature is ad hoc and each
# build has to be granted anew.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# For Apple silicon and Intel alike: both can run the macOS this needs.
archs=(--arch arm64 --arch x86_64)
swift build -c release "${archs[@]}"
bin=$(swift build -c release "${archs[@]}" --show-bin-path)
app=build/Mudra.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Mudra" "$app/Contents/MacOS/Mudra"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

source scripts/signing.sh
sign=(codesign --force --sign "$identity" --identifier io.adithyan.mudra)
if [[ "$identity" != - ]]; then
  # The hardened runtime and a timestamp are what notarization asks for.
  sign+=(--options runtime --entitlements Resources/Mudra.entitlements)
  [[ -n "${MUDRA_RELEASE:-}" ]] && sign+=(--timestamp)
fi
if ! "${sign[@]}" "$app"; then
  [[ -n "${MUDRA_RELEASE:-}" ]] && exit 1
  echo "Developer ID signing failed; falling back to an ad hoc signature" >&2
  codesign --force --sign - --identifier io.adithyan.mudra "$app"
fi
echo "$app"
