#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# The shared repository check, on machines that have it.
check=${REPO_FAST_CHECK:-$HOME/GitHub/scripts/bin/repo-fast-check}
if [[ -x "$check" ]]; then
  "$check" --scope staged --check-shell --no-input
fi
