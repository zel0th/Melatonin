#!/bin/bash
set -euo pipefail
(cd dist && shasum -a 256 -c SHA256SUMS)
TMP="$(mktemp -d)"
PID=""
cleanup() {
  if [[ -n "$PID" ]]; then kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT
ditto -x -k dist/Melatonin-0.1.6-macOS-arm64.zip "$TMP"
APP="$TMP/Melatonin.app"
BIN="$APP/Contents/MacOS/Melatonin"
test -x "$BIN"
test "$(lipo -archs "$BIN")" = arm64
test "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" = com.zel0th.Melatonin
test "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = 0.1.6
test "$(plutil -extract CFBundleIconFile raw "$APP/Contents/Info.plist")" = AppIcon
test -s "$APP/Contents/Resources/AppIcon.icns"
codesign --verify --strict --verbose=2 "$APP"
# Fresh user preferences on the hosted runner, no attached test discs, no sleep request.
# Exercise the packaged app's real entry point, not just library tests.
"$BIN" -AppleLanguages '(ru)' -AppleLocale ru_RU -disk.module NO -disk.auto NO -startOnLaunch NO >"$TMP/launch.log" 2>&1 &
PID="$!"
for i in {1..8}; do
  sleep 1
  if ! kill -0 "$PID" 2>/dev/null; then cat "$TMP/launch.log"; exit 1; fi
done
cat "$TMP/launch.log"
echo "Packaged arm64 application remained alive for 8 seconds with automatic disks disabled."
