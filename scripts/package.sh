#!/bin/bash
# Makes the public download: dist/<name>.dmg, for Apple silicon and Intel Macs, and its checksum.
# Works on a copy of the files git knows, in a neutral folder, so that nothing about this Mac ends up inside.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME=$(sed -nE 's/^APP_NAME = (.+)$/\1/p' "$ROOT/Config/App.xcconfig")
WORK=$(mktemp -d /tmp/diskrush-build.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
VERSION=$(sed -nE 's/.*MARKETING_VERSION = ([0-9.]+);.*/\1/p' "$ROOT/$NAME.xcodeproj/project.pbxproj" | head -1)
APP="$WORK/out/Build/Products/Release/$NAME.app"
DMG="$ROOT/dist/$NAME.dmg"

mkdir -p "$WORK/src" "$WORK/dmg" "$ROOT/dist"
rm -f "$DMG" "$DMG.sha256"
(cd "$ROOT" && git ls-files -z | xargs -0 tar cf -) | tar xf - -C "$WORK/src"

echo "==> Building $NAME $VERSION"
xcodebuild -project "$WORK/src/$NAME.xcodeproj" -scheme "$NAME" -configuration Release -derivedDataPath "$WORK/out" \
  -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" DEPLOYMENT_POSTPROCESSING=YES build -quiet
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"

echo "==> Checking what is inside"
fail() { echo "STOPPED: $1" >&2; exit 1; }
BIN="$APP/Contents/MacOS/$NAME"
[[ "$(lipo -archs "$BIN" | tr ' ' '\n' | sort | xargs)" == "arm64 x86_64" ]] || fail "not built for both kinds of Mac"
[[ "$(codesign -dvv "$APP" 2>&1)" != *"Authority="* ]] || fail "signed with a personal certificate"
[[ "$(codesign -dvv "$APP" 2>&1)" == *"TeamIdentifier=not set"* ]] || fail "carries a team ID"
# Home folders, this account's name and e-mail, any e-mail address. The app's own identifier is fine,
# and so is the public GitHub login in it (io.github.LOGIN.app).
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
LOGIN=$(cut -d. -f3 <<< "$ID")
MINE="$HOME|$(id -un)|$(git -C "$ROOT" config user.email || echo "$HOME")|[A-Za-z0-9._+-]+@[A-Za-z0-9-]+\.(com|org|net|io|me|in)|Apple Development"
while IFS= read -r file; do
  if strings -a "$file" | sed -e "s/$ID//g" -e "s/$LOGIN//g" | grep -iE "$MINE" >&2; then fail "personal text in ${file#"$APP/"}"; fi
done < <(find "$APP" -type f)
"$ROOT/scripts/no-thread-checks.sh" "$BIN" || fail "it can crash while something animates"
"$BIN" --check "$WORK/src" >/dev/null || fail "the built app can't scan"

echo "==> Disk image"
cp -R "$APP" "$WORK/dmg/"; ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname "$NAME $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$DMG" -quiet
(cd "$ROOT/dist" && shasum -a 256 "$NAME.dmg" | tee "$NAME.dmg.sha256")
