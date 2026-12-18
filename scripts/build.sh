#!/bin/bash
# Builds Beam.app into ./build, ad-hoc signs it, and (with --install) copies it to /Applications and launches it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/Beam.app

swift build -c release
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Beam "$APP/Contents/MacOS/Beam"

if [ ! -f Resources/AppIcon.icns ]; then
  ICONSET=build/AppIcon.iconset
  swift scripts/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

VERSION=$(cat VERSION 2>/dev/null || echo 1.0.0)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Beam</string>
  <key>CFBundleDisplayName</key><string>Beam</string>
  <key>CFBundleIdentifier</key><string>app.beam.displays</string>
  <key>CFBundleExecutable</key><string>Beam</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.beam.displays</string>
    <key>CFBundleURLSchemes</key><array><string>beam</string></array>
  </dict></array>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Beam 2>/dev/null || true
  sleep 0.5
  rm -rf /Applications/Beam.app
  cp -R "$APP" /Applications/Beam.app
  open /Applications/Beam.app
  echo "Installed to /Applications/Beam.app"
fi
