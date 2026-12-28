#!/bin/bash
set -euo pipefail
swift build -c release --product WakeGlass
BIN="$(swift build -c release --show-bin-path)"
APP="$PWD/dist/WakeGlass.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp "$BIN/WakeGlass" "$APP/Contents/MacOS/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swift scripts/icon.swift "$PWD/dist"
iconutil -c icns "$PWD/dist/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
for f in "$APP"/Contents/Resources/*.lproj/Localizable.strings; do plutil -lint "$f"; done
codesign --force --sign - --options runtime "$APP"
codesign --verify --strict --verbose=2 "$APP"
test "$(lipo -archs "$APP/Contents/MacOS/WakeGlass")" = arm64
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/WakeGlass-0.1.0-macOS-arm64.zip
(cd dist && shasum -a 256 WakeGlass-0.1.0-macOS-arm64.zip > SHA256SUMS)
