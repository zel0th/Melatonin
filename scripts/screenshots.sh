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
  for N in menu menu-app-session menu-collapsed menu-other-expanded menu-disks-expanded menu-disks-collapsed menu-collapsed-again menu-active-collapsed menu-active-restored menu-small-display settings extensions statistics menu-disk-inventory disk-inventory-settings disk-status-menu disk-policies-settings disk-policies-narrow-light disk-policies-wide-dark disk-status-error-menu disk-status-error-details; do test -s "$OUT/$N.png"; done
done
cp "$PWD/dist/AppIcon.iconset/icon_512x512@2x.png" "$PWD/dist/readme-screenshots/app-icon.png"
(cd dist/readme-screenshots && shasum -a 256 app-icon.png en/*.png ru/*.png > SHA256SUMS)
# Use a unique bundle ID and disposable app, on the hosted runner only.
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then exit 0; fi
# Reuse this already built test binary; the actual release bundle is untouched.
HARNESS="$TMP/MelatoninLifetimeHarness.app"
ditto "$APP" "$HARNESS"
plutil -replace CFBundleIdentifier -string com.zel0th.Melatonin.LifetimeHarness "$HARNESS/Contents/Info.plist"
plutil -remove CFBundleURLTypes "$HARNESS/Contents/Info.plist"
codesign --force --sign - "$HARNESS"
HELPER="$TMP/DisposableTestApp.app"
mkdir -p "$HELPER/Contents/MacOS" "$TMP/lifetime-signals"
cat > "$HELPER/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>DisposableTestApp</string>
<key>CFBundleIdentifier</key><string>com.zel0th.Melatonin.DisposableTestApp</string>
<key>CFBundleExecutable</key><string>DisposableTestApp</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
swiftc -parse-as-library scripts/AppLifetimeFixture.swift -o "$HELPER/Contents/MacOS/DisposableTestApp"
codesign --force --sign - "$HELPER"
MELATONIN_LIFETIME_FIXTURE_APP="$HELPER" MELATONIN_LIFETIME_FIXTURE_DIR="$TMP/lifetime-signals" \
  "$HARNESS/Contents/MacOS/Melatonin" -disk.module NO -disk.auto NO -startOnLaunch NO -startOnWake NO -pauseTriggers YES -aliveEnabled NO -notifications NO

