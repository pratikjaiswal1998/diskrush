#!/bin/bash
# Tries the finished download the way a person gets it. Changes nothing outside a temporary folder.
# Usage: scripts/try-download.sh FOLDER-WITH-THE-DMG [--window]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TEMP=$(mktemp -d)
cd "$1"
shasum -a 256 -c ./*.dmg.sha256
hdiutil attach ./*.dmg -mountpoint "$TEMP/disk" -nobrowse -readonly -quiet
cp -R "$TEMP"/disk/*.app "$TEMP/"
hdiutil detach "$TEMP/disk" -quiet
APP=$(ls -d "$TEMP"/*.app); NAME=$(basename "$APP" .app); BIN="$APP/Contents/MacOS/$NAME"
codesign --verify --strict --verbose "$APP"

mkdir -p "$TEMP/files/inner"
head -c 5000000 /dev/urandom > "$TEMP/files/five.mov"
head -c 70000 /dev/urandom > "$TEMP/files/inner/small.txt"
ln "$TEMP/files/five.mov" "$TEMP/files/inner/same file.mov"
XCODE=$(xcode-select -p); XCODE="${XCODE%/Contents/Developer}"
for folder in "$TEMP/files" "$XCODE" /usr; do
  echo "== $folder"
  report=$("$BIN" --check "$folder")
  echo "$report"
  ours=$(plutil -extract bytesOnDisk raw -o - - <<< "$report")
  theirs=$(( $(du -skx "$folder" 2>/dev/null | cut -f1 || true) * 1024 ))
  difference=$(( ours > theirs ? ours - theirs : theirs - ours ))
  echo "du says $theirs, difference $difference"
  # Within 1 percent: other programs may be writing, and du counts folders themselves on some disks.
  (( difference * 100 <= theirs + 819200 )) || { echo "TOO FAR OFF"; exit 1; }
done

if [[ "${2:-}" == "--window" ]]; then
  open "$APP"
  swift "$HERE/window-check.swift" "$NAME"
  sleep 10
  pgrep -x "$NAME" >/dev/null && echo "still running after 10 seconds"
  screencapture -x "$1/window.png" || true
  pkill -x "$NAME"
fi
