#!/bin/zsh
#
# test.sh: Run the ComfySocks test suites.
#
# Usage: Scripts/test.sh [--ui]
#   Runs the ComfySocksTests unit suite by default; --ui also runs ComfySocksUITests.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

killall ComfySocks 2>/dev/null || true

ARGS=(-project ComfySocks.xcodeproj -scheme ComfySocks -derivedDataPath build/DerivedData -destination 'platform=macOS')
if [[ "${1:-}" == "--ui" ]]; then
    echo "==> Running unit and UI tests"
    xcodebuild test "${ARGS[@]}"
else
    echo "==> Running unit tests (ComfySocksTests)"
    xcodebuild test "${ARGS[@]}" -only-testing:ComfySocksTests
fi
