#!/bin/bash
# Stops if a built program still has Swift's run-time check for the main thread (see OTHER_SWIFT_FLAGS in Config/App.xcconfig).
# Usage: scripts/no-thread-checks.sh PROGRAM
set -euo pipefail
ARCHS=$(lipo -archs "$1")
for ARCH in $ARCHS; do
  NEEDS=$(nm -u -arch "$ARCH" "$1")
  # Every Swift program needs something from Swift. An empty list means that nothing was looked at.
  grep -q '_swift_' <<< "$NEEDS" || { echo "$1 ($ARCH): can't list what it needs" >&2; exit 1; }
  if grep -q '_swift_task_reportUnexpectedExecutor' <<< "$NEEDS"; then echo "$1 ($ARCH): has checks for the main thread" >&2; exit 1; fi
done
[[ -n "$ARCHS" ]] && echo "No run-time checks for the main thread ($ARCHS)"
