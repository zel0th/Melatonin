#!/bin/bash
set -euo pipefail
swift build -c release --product Melatonin
BIN="$(swift build -c release --show-bin-path)"
APP="$PWD/dist/Melatonin.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp "$BIN/Melatonin" "$APP/Contents/MacOS/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swift scripts/icon.swift "$PWD/dist"
iconutil -c icns "$PWD/dist/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
for f in "$APP"/Contents/Resources/*.lproj/Localizable.strings; do plutil -lint "$f"; done
codesign --force --sign - --options runtime "$APP"
codesign --verify --strict --verbose=2 "$APP"
test "$(lipo -archs "$APP/Contents/MacOS/Melatonin")" = arm64
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/Melatonin-0.1.2-macOS-arm64.zip
(cd dist && shasum -a 256 Melatonin-0.1.2-macOS-arm64.zip > SHA256SUMS)
