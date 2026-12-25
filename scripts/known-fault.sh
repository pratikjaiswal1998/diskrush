#!/bin/bash
# Runs a check. GitHub's virtual macOS 15 Intel Macs sometimes stop any app inside Apple's Metal, because their
# graphics card has no architecture: https://github.com/actions/runner-images/issues/15251
# There, and only with that message, the check gets one more try. Every other failure counts.
# Usage: scripts/known-fault.sh MACHINE COMMAND...
set -uo pipefail
MACHINE=$1; shift
FAULT='+[MTLLoader sliceIDForDevice:legacyDriverVersion:airntDriverVersion:]'
START=$(mktemp); LOG=$(mktemp)
"$@" 2>&1 | tee "$LOG"; result=${PIPESTATUS[0]}
[[ $result == 0 ]] && exit 0
[[ $MACHINE == macos-15-intel ]] || exit "$result"
sleep 5 # The crash report takes a moment.
if grep -qF "$FAULT" "$LOG" || find ~/Library/Logs/DiagnosticReports -name '*.ips' -newer "$START" -exec grep -lF "$FAULT" {} + 2>/dev/null | grep -q .; then
  echo "KNOWN FAULT of this virtual Mac (Metal: no device architecture). Trying once more."
  "$@"; exit
fi
exit "$result"
