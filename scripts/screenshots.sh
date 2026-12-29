#!/bin/bash
set -euo pipefail
swift build --scratch-path .build-docs -c release -Xswiftc -DMELATONIN_SCREENSHOTS --product Melatonin
BIN="$(swift build --scratch-path .build-docs -c release -Xswiftc -DMELATONIN_SCREENSHOTS --show-bin-path)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Melatonin.app"
ditto dist/Melatonin.app "$APP"
cp "$BIN/Melatonin" "$APP/Contents/MacOS/Melatonin"
codesign --force --sign - "$APP"
for LANG_CODE in en ru; do
  OUT="$PWD/dist/readme-screenshots/$LANG_CODE"
  mkdir -p "$OUT"
  if [[ "$LANG_CODE" == ru ]]; then LOCALE=ru_RU; else LOCALE=en_US; fi
  MELATONIN_SCREENSHOT_DIR="$OUT" "$APP/Contents/MacOS/Melatonin" -AppleLanguages "($LANG_CODE)" -AppleLocale "$LOCALE"
  for N in menu menu-app-session settings extensions statistics; do test -s "$OUT/$N.png"; done
done
(cd dist/readme-screenshots && shasum -a 256 en/*.png ru/*.png > SHA256SUMS)
