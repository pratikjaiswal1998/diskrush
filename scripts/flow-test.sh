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
"$1/Contents/MacOS/$(basename "$1" .app)" --flow-test "$FOLDER"
