#!/usr/bin/env bash
# Makes this Mac forget Mudra, so the next download is a true first install:
# quits it and removes the app, its settings, log, preferences, downloaded disk
# images and its Camera and Accessibility permissions. For trying the first run
# again; on another Mac: ssh <host> 'bash -s -- --yes' < scripts/forget-mudra.sh
# The "Open at login" entry in System Settings is macOS's own and is not removed.
set -uo pipefail
[[ "${1:-}" == --yes ]] || { echo "This deletes Mudra and its settings from this Mac. Run again with --yes." >&2; exit 1; }

pkill -x Mudra || true
while pgrep -x Mudra >/dev/null; do sleep 0.2; done
# While the app is still there: macOS only knows whose permissions these are as long as it is.
tccutil reset Camera io.adithyan.mudra >/dev/null 2>&1 || echo "The camera permission could not be reset (is Mudra installed?)." >&2
tccutil reset Accessibility io.adithyan.mudra >/dev/null 2>&1 || true
for volume in /Volumes/Mudra*; do
  [[ -d "$volume" ]] && hdiutil detach "$volume" -force -quiet
done
rm -rf "/Applications/Mudra.app" "$HOME/Applications/Mudra.app"
rm -rf "$HOME/Library/Application Support/Mudra" "$HOME/Library/Logs/Mudra"
defaults delete io.adithyan.mudra >/dev/null 2>&1 || true
rm -f "$HOME/Library/Preferences/io.adithyan.mudra.plist"
rm -f "$HOME"/Downloads/Mudra*.dmg
echo "Mudra is gone from $(scutil --get ComputerName 2>/dev/null || hostname)."
