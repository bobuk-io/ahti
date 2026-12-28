#!/bin/bash
# Builds build/Ahti.app for this Mac. Not a release: signed only for local use.
set -euo pipefail
cd "$(dirname "$0")"
PATH="$PWD/../.toolchain/bin:$PATH"
app=build/Ahti.app
mkdir -p "$app/Contents/MacOS"
blood build -o "$app/Contents/MacOS/Ahti"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.bobuk.ahti.blood</string>
<key>CFBundleName</key><string>Ahti</string>
<key>CFBundleExecutable</key><string>Ahti</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>ru</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$app"
echo "$PWD/$app"
