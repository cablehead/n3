#!/bin/sh
# Builds bin/N3Rec.app from main.swift. macOS asks the person to allow it
# Screen Recording and Input Monitoring the first time it runs. Sign it with
# a certificate (N3_SIGN, a codesigning identity's name) so the grants
# survive a rebuild: an ad-hoc signed app is a new app to macOS each time.
set -e
cd "$(dirname "$0")"
app=../../bin/N3Rec.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -o "$app/Contents/MacOS/n3-rec" main.swift
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>n3.rec</string>
  <key>CFBundleName</key><string>N3Rec</string>
  <key>CFBundleExecutable</key><string>n3-rec</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
</dict>
</plist>
PLIST
codesign --force --sign "${N3_SIGN:--}" "$app"
echo "built $app"
