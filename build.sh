#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MonitorToggle.app"

swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

cp "$(swift build -c release --show-bin-path)/MonitorToggle" "$APP/Contents/MacOS/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MonitorToggle</string>
    <key>CFBundleIdentifier</key><string>local.MonitorToggle</string>
    <key>CFBundleName</key><string>MonitorToggle</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSBluetoothAlwaysUsageDescription</key><string>Switches the listening mode of connected AirPods.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

echo "Built $APP"
