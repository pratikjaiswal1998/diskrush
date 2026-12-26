#!/bin/bash
# Uninstalls real apps with a Debug build and puts them back. Only for GitHub's test machines.
# The app says which results are fine: macOS may refuse, but not by half. Nothing in here waits for ever.
# Usage: scripts/uninstall-real-apps.sh shell|own path/to/Debug/<name>.app PICTURES
set -uo pipefail
[[ "${GITHUB_ACTIONS:-}" == true ]] || { echo "This moves real apps, so it only runs on a test machine." >&2; exit 1; }
HOW=$1; APP="$(cd "$2" && pwd)"; BIN="$APP/Contents/MacOS/$(basename "$APP" .app)"
mkdir -p "$3"; PICTURES="$(cd "$3" && pwd)"; result=0

# Runs a command for so many seconds at most.
limit() {
  local seconds=$1; shift
  "$@" & local job=$!
  for (( i = 0; i < seconds * 2; i++ )); do
    kill -0 $job 2>/dev/null || { wait $job; return; }
    sleep 0.5
  done
  echo "STOPPED after $seconds seconds: $*"
  kill -9 $job 2>/dev/null; wait $job 2>/dev/null
  return 124
}
picture() { limit 20 screencapture -x "$PICTURES/$1.png" || true; }
intact() {
  for NAME in Firefox "Google Chrome"; do
    [[ ! -d "/Applications/$NAME.app" ]] || limit 120 codesign --verify --verbose=1 "/Applications/$NAME.app" || result=1
  done
}
# Homebrew marks what it installs as coming from the Internet. macOS then asks before the first opening, and nobody is here
# to answer. This does what a click on Open would.
unmark() {
  local app="/Applications/$1.app"
  [[ -d "$app" ]] || return 0
  limit 60 xattr -dr com.apple.quarantine "$app" 2>/dev/null || limit 60 sudo -n xattr -dr com.apple.quarantine "$app" || true
  if xattr -p com.apple.quarantine "$app" >/dev/null 2>&1; then echo "$1: the quarantine mark is still there"; else echo "$1: no quarantine mark"; fi
}
# Opened once, so that they have files and are running.
start() {
  local name=$1; shift
  [[ -d "/Applications/$name.app" ]] || { echo "$name isn't on this Mac"; return 0; }
  unmark "$name"
  if limit 60 open -g -a "$name" "$@"; then echo "$name: opened"; else echo "$name: open failed"; fi
}

# An app that the first step lost must not make the second one look fine.
SEEN="$PICTURES/apps.txt"
for NAME in Firefox "Google Chrome"; do
  if [[ -d "/Applications/$NAME.app" ]]; then echo "$NAME" >> "$SEEN"
  elif grep -qx "$NAME" "$SEEN" 2>/dev/null; then echo "FAIL  $NAME was here before and is gone"; result=1; fi
done

intact
start Firefox
case $HOW in
  shell)
    # Without its first-run window, which would keep it from quitting. Where no icon ever comes it hangs instead, and doesn't
    # quit when asked, so there it stays closed. Firefox is open on every Mac.
    if [[ -n "${TEST_RUNNER_NO_ICON_SERVICE:-}" ]]; then echo "Google Chrome: left closed, this Mac's icon service doesn't answer"
    else start "Google Chrome" --args --no-first-run --no-default-browser-check; fi
    sleep 20; picture 0-open
    for NAME in Firefox "Google Chrome"; do
      echo "== $NAME, from the shell"
      limit 200 "$BIN" --uninstall-test "$NAME" "$PICTURES/shell" || result=1
    done
    picture 0-after ;;
  own)
    # As a program of its own, without the shell's permissions.
    sleep 20; picture 4-own-before
    echo "== Firefox, as its own program"
    OUT="$PICTURES/own.txt"; ERRORS="$PICTURES/own-errors.txt"; : > "$OUT"; : > "$ERRORS"
    limit 200 open -n -W --env CI=1 --stdout "$OUT" --stderr "$ERRORS" "$APP" --args --uninstall-test Firefox "$PICTURES/own" || true
    picture 4-own-program
    pkill -9 -f -- '--uninstall-test Firefox' || true
    echo "-- own.txt"; cat "$OUT"; echo "-- own-errors.txt"; tail -20 "$ERRORS"
    grep -qx 'ALL OK' "$OUT" || result=1 ;;
  *) echo "shell or own?" >&2; exit 1 ;;
esac
intact
exit $result
