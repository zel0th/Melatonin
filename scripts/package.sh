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
# Validate every native pixel size, plus the alpha channel of the transparent canvas.
for spec in 16:1 16:2 32:1 32:2 128:1 128:2 256:1 256:2 512:1 512:2; do
  size="${spec%%:*}"; scale="${spec##*:}"; suffix=""
  if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
  file="$PWD/dist/AppIcon.iconset/icon_${size}x${size}${suffix}.png"
  test -s "$file"
  pixels=$((size*scale))
  test "$(sips -g pixelWidth "$file" | awk '/pixelWidth:/ {print $2}')" = "$pixels"
  test "$(sips -g pixelHeight "$file" | awk '/pixelHeight:/ {print $2}')" = "$pixels"
  test "$(sips -g hasAlpha "$file" | awk '/hasAlpha:/ {print $2}')" = yes
done
iconutil -c icns "$PWD/dist/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
test -s "$APP/Contents/Resources/AppIcon.icns"
test "$(plutil -extract CFBundleIconFile raw "$APP/Contents/Info.plist")" = AppIcon
plutil -lint "$APP/Contents/Info.plist"
for f in "$APP"/Contents/Resources/*.lproj/Localizable.strings; do plutil -lint "$f"; done
codesign --force --sign - --options runtime "$APP"
codesign --verify --strict --verbose=2 "$APP"
test "$(lipo -archs "$APP/Contents/MacOS/Melatonin")" = arm64
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/Melatonin-0.1.6-macOS-arm64.zip
(cd dist && shasum -a 256 Melatonin-0.1.6-macOS-arm64.zip > SHA256SUMS)
