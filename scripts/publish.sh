#!/usr/bin/env bash
# Publishes the DMG that scripts/release.sh built: uploads it to the updates
# bucket, then the small latest.json that every installed copy reads once a day
# (Sources/Mudra/Updater.swift). The DMG goes first, so the file that announces
# a version never names a download that is not there yet.
# Needs the Cloudflare lines in release.local.env (see release.env.example).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

[[ -f release.local.env ]] && source release.local.env
command -v gh >/dev/null || { echo "gh is missing; it makes the GitHub release (brew install gh)" >&2; exit 1; }
# The GitHub release is tagged at this commit, so it has to be what was built and pushed.
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "Commit your changes first: the release is tagged at HEAD" >&2; exit 1; }
git fetch -q origin
[[ "$(git rev-parse HEAD)" == "$(git rev-parse @{u})" ]] || { echo "Push first: HEAD is not what origin has" >&2; exit 1; }
for name in MUDRA_CLOUDFLARE_API_TOKEN_FILE MUDRA_CLOUDFLARE_ACCOUNT_ID_FILE; do
  [[ -f "${!name:-}" ]] || { echo "$name is not set to a file; see release.env.example" >&2; exit 1; }
done
bucket=${MUDRA_UPDATES_BUCKET:-mudra-updates}
host=https://mudra-updates.adithyan.io

# From the app that release.sh put in the DMG, not from the source tree, which may have moved on.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Mudra.app/Contents/Info.plist)
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' build/Mudra.app/Contents/Info.plist)
dmg=build/release/Mudra-$version.dmg
[[ -f "$dmg" && ! "$dmg" -ot build/Mudra.app ]] || { echo "$dmg is missing or older than build/Mudra.app; run scripts/release.sh first" >&2; exit 1; }
[[ "$build" =~ ^[0-9]+$ ]] || { echo "CFBundleVersion must be a whole number; installed copies compare it as one" >&2; exit 1; }
# A published name is cached for good and its hash is in copies' hands; a rebuilt DMG needs a new version.
if curl -fsI "$host/releases/Mudra-$version.dmg" >/dev/null 2>&1; then
  echo "Mudra-$version.dmg is already published; bump the version numbers and release again" >&2; exit 1
fi
xcrun stapler validate "$dmg" >/dev/null || { echo "$dmg is not notarized and stapled" >&2; exit 1; }
# What changed, for the GitHub release: this version's section of CHANGELOG.md.
notes=$(awk -v v="## $version" '$0 == v { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md | sed -e '/./,$!d')
[[ -n "$notes" ]] || { echo "CHANGELOG.md has no section '## $version'; write what changed first" >&2; exit 1; }
sha=$(shasum -a 256 "$dmg" | cut -d' ' -f1)

feed=build/release/latest.json
printf '{"version":"%s","build":%s,"url":"%s/releases/Mudra-%s.dmg","sha256":"%s"}\n' "$version" "$build" "$host" "$version" "$sha" >"$feed"

export CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID
CLOUDFLARE_API_TOKEN=$(tr -d '\n' <"$MUDRA_CLOUDFLARE_API_TOKEN_FILE")
CLOUDFLARE_ACCOUNT_ID=$(tr -d '\n' <"$MUDRA_CLOUDFLARE_ACCOUNT_ID_FILE")
put() {
  pnpm dlx wrangler@4.151.3 r2 object put "$bucket/$1" --file "$2" --content-type "$3" --cache-control "$4" --remote >/dev/null
}
put "releases/Mudra-$version.dmg" "$dmg" application/x-apple-diskimage "public, max-age=31536000, immutable"
# What a Mac out there gets, checked before any copy is told about it.
served=$(curl -fsSL "$host/releases/Mudra-$version.dmg" | shasum -a 256 | cut -d' ' -f1)
[[ "$served" == "$sha" ]] || { echo "The served DMG does not match the built one; latest.json was left as it was" >&2; exit 1; }
put latest.json "$feed" application/json "no-cache"
curl -fsS "$host/latest.json"
# The same DMG on GitHub, tagged at the commit it was built from. A failure here leaves the
# update feed published; run just this command again.
gh release create "v$version" "$dmg" --target "$(git rev-parse HEAD)" --title "Mudra $version" --latest \
  --notes "$notes

Download the DMG below, or from https://mudra.adithyan.io. SHA-256: $sha" ||
  echo "The GitHub release failed; run: gh release create v$version $dmg --target $(git rev-parse HEAD) --title 'Mudra $version'" >&2
echo "Published $version (build $build). The site's download link is a redirect in the website's own repository; point it at Mudra-$version.dmg."
