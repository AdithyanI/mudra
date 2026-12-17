#!/usr/bin/env bash
# Replays the eval build's recordings through the rules as they are now and
# scores them: what fired against what a sample session asked for, and what
# fired around each mark made from the Eval menu.
#   scripts/eval.sh [recordings or folders] [--frames <from> <to>] [--fires] [--every-pose]
# --fires lists every fire, to diff one set of rules against another. --every-pose judges as if every pose
# were switched on for either hand: how a new pose does on old recordings.
# With no path it reads the folder chosen in the eval build's Settings.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

swift build -Xswiftc -DEVAL >/dev/null
exec .build/debug/Mudra --eval "$@"
