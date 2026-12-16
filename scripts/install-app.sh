#!/usr/bin/env bash
# Builds Mudra, replaces /Applications/Mudra.app and starts it. --eval installs
# the eval build (see build-app.sh); without it, the normal app goes back.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

scripts/build-app.sh "$@"
pkill -x Mudra || true
# Opening while the old copy is still quitting fails, as only one may run.
while pgrep -x Mudra >/dev/null; do sleep 0.2; done
rm -rf /Applications/Mudra.app
# An ad hoc build is a new program to macOS: the old Accessibility entry stays
# switched on in System Settings but no longer applies. Clear it so the next
# key press asks afresh. A Developer ID build keeps its permissions.
if codesign -dv build/Mudra.app 2>&1 | grep -q 'Signature=adhoc'; then
  tccutil reset Accessibility io.adithyan.mudra >/dev/null || true
fi
cp -R build/Mudra.app /Applications/Mudra.app
open /Applications/Mudra.app || { sleep 1; open /Applications/Mudra.app; }
echo /Applications/Mudra.app
