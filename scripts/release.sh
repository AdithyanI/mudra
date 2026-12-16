#!/usr/bin/env bash
# Builds the download: build/release/Mudra-<version>.dmg, signed with the
# Developer ID, notarized by Apple and stapled, so it opens on any Mac without
# a Gatekeeper warning. Needs release.local.env (see release.env.example).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

source scripts/signing.sh
for name in MUDRA_NOTARY_KEY_FILE MUDRA_NOTARY_KEY_ID_FILE MUDRA_NOTARY_ISSUER_ID_FILE; do
  [[ -f "${!name:-}" ]] || { echo "$name is not set to a file; see release.env.example" >&2; exit 1; }
done
[[ "$identity" != - ]] || { echo "No Developer ID to sign with; see release.env.example" >&2; exit 1; }

MUDRA_RELEASE=1 scripts/build-app.sh >/dev/null
app=build/Mudra.app
codesign --verify --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
[[ "$version" != *-eval ]] || { echo "build/Mudra.app is an eval build; it is never released" >&2; exit 1; }

out=build/release
dmg=$out/Mudra-$version.dmg
mkdir -p "$out"
rm -f "$dmg"
# dmgbuild writes the window's layout (scripts/dmg-settings.py) into the image itself, without Finder.
uvx --from dmgbuild==1.6.5 dmgbuild -s scripts/dmg-settings.py -D app="$app" Mudra "$dmg" >/dev/null 2>&1
[[ -f "$dmg" ]] || { echo "dmgbuild did not produce $dmg; it needs uv (brew install uv)" >&2; exit 1; }
codesign --force --sign "$identity" --timestamp "$dmg"

xcrun notarytool submit "$dmg" --wait \
  --key "$MUDRA_NOTARY_KEY_FILE" \
  --key-id "$(tr -d '\n' <"$MUDRA_NOTARY_KEY_ID_FILE")" \
  --issuer "$(tr -d '\n' <"$MUDRA_NOTARY_ISSUER_ID_FILE")"
# The ticket can take a minute to reach Apple's servers after "Accepted".
for attempt in 1 2 3 4 5 6 7 8; do
  xcrun stapler staple "$dmg" >/dev/null 2>&1 && break
  [[ $attempt != 8 ]] || { echo "Notarized, but the ticket could not be stapled; run xcrun stapler staple $dmg later" >&2; exit 1; }
  sleep 30
done
# The same question Gatekeeper asks when someone opens the download.
spctl --assess --type open --context context:primary-signature --verbose "$dmg"

cp "$dmg" "$out/Mudra.dmg"
shasum -a 256 "$dmg"
