#!/bin/bash
# Clicks through a Debug build of the app with dummy files in a new temporary folder.
# Usage: scripts/flow-test.sh path/to/Debug/<name>.app
set -euo pipefail
FOLDER=$(mktemp -d "${TMPDIR:-/tmp}/flow-test.XXXXXX")
mkdir -p "$FOLDER/films/raw" "$FOLDER/docs"
for file in films/a.mov:9 films/b.mov:4 films/raw/c.dng:3 big.zip:6 docs/d.pdf:2; do
  dd if=/dev/urandom of="$FOLDER/${file%%:*}" bs=1048576 count="${file##*:}" 2>/dev/null
done
head -c 300000 /dev/urandom > "$FOLDER/note.txt"
BIN="$1/Contents/MacOS/$(basename "$1" .app)"

run() {
  "$BIN" "$@" & APP=$!
  for (( i = 0; i < 360; i++ )); do
    kill -0 $APP 2>/dev/null || { wait $APP; return; }
    sleep 1
  done
  echo "STUCK for 6 minutes. This is what it is doing:"
  sample $APP 3 -mayDie 2>/dev/null | head -150 || true
  kill -9 $APP
  return 1
}
run --flow-test "$FOLDER"
echo "== Every button, in a usual and in the smallest window"
run --button-test
