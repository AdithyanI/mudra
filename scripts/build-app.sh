#!/usr/bin/env bash
# Builds build/Mudra.app. macOS ties the camera and Accessibility permissions
# to the signature, so the app is signed with a Developer ID when this Mac is
# set up for it (scripts/signing.sh): every build is then the same app to
# macOS and nothing is asked again. Otherwise the signature is ad hoc and each
# build has to be granted anew.
#
# --eval builds the eval version: the same app plus a recorder for tuning
# recognition (Sources/Mudra/Recorder.swift, compiled only with EVAL). It is
# never a release: release.sh refuses it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

flags=()
if [[ "${1:-}" == --eval ]]; then
  [[ -n "${MUDRA_RELEASE:-}" ]] && { echo "an eval build is never a release" >&2; exit 1; }
  flags=(-Xswiftc -DEVAL)
fi

# For Apple silicon and Intel alike: both can run the macOS this needs.
archs=(--arch arm64 --arch x86_64)
swift build -c release "${archs[@]}" ${flags[@]+"${flags[@]}"}
bin=$(swift build -c release "${archs[@]}" --show-bin-path)
app=build/Mudra.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Mudra" "$app/Contents/MacOS/Mudra"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ ${#flags[@]} -gt 0 ]]; then
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version-eval" "$app/Contents/Info.plist"
  # Which source made a recording: each file's first line carries it.
  commit=$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
  [[ -z "$(git status --porcelain 2>/dev/null)" ]] || commit+=+
  /usr/libexec/PlistBuddy -c "Add :MudraCommit string $commit" "$app/Contents/Info.plist"
fi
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
