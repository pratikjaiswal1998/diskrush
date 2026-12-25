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
XCODE=$(xcode-select -p); XCODE=$(realpath "${XCODE%/Contents/Developer}")
ln -s files "$TEMP/link"
for folder in "$TEMP/files" "$TEMP/link" "$XCODE" /usr; do
  echo "== $folder"
  worked=yes; report=$("$BIN" --check "$folder") || worked=no
  echo "$report"
  [[ $worked == yes ]] || { echo "THE CHECK FAILED"; exit 1; }
  ours=$(plutil -extract bytesOnDisk raw -o - - <<< "$report")
  theirs=$(( $(du -skxH "$folder" 2>/dev/null | cut -f1 || true) * 1024 ))
  difference=$(( ours > theirs ? ours - theirs : theirs - ours ))
  echo "du says $theirs, difference $difference"
  # Within 1 percent: other programs may be writing, and du counts folders themselves on some disks.
  (( difference * 100 <= theirs + 819200 )) || { echo "TOO FAR OFF"; exit 1; }
done

if [[ "${2:-}" == "--window" ]]; then
  open "$APP" --args --scan /Applications
  swift "$HERE/window-check.swift" "$NAME"
  sleep 30
  pgrep -x "$NAME" >/dev/null || { echo "THE APP IS GONE"; exit 1; }
  echo "still running after 30 seconds and a scan of /Applications"
  # Only on test machines: elsewhere macOS would ask the person for permission.
  [[ -z "${CI:-}" ]] || screencapture -x "$1/window.png" || true
  pkill -x "$NAME"
fi
