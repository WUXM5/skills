#!/bin/bash
# Build rkurgent.
#
# Package it as an .app bundle: a plain command-line executable cannot obtain
# kTCCServiceReminders authorization. requestFullAccess silently returns
# granted=0, after which remindd rejects the connection (4097).
set -euo pipefail
cd "$(dirname "$0")"

APP="RKUrgent.app"
BIN="$APP/Contents/MacOS/RKUrgent"

command -v clang >/dev/null || { echo "clang is required (install Xcode Command Line Tools with: xcode-select --install)" >&2; exit 1; }

mkdir -p "$APP/Contents/MacOS"
clang -fobjc-arc -O2 -o "$BIN" rkurgent.m -framework Foundation -framework EventKit

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>RKUrgent</string>
  <key>CFBundleIdentifier</key><string>local.rkurgent</string>
  <key>CFBundleName</key><string>RKUrgent</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSRemindersFullAccessUsageDescription</key><string>Create reminders and enable their urgent alarms</string>
  <key>NSRemindersUsageDescription</key><string>Create reminders and enable their urgent alarms</string>
</dict></plist>
PLIST

codesign -s - -f "$APP" >/dev/null 2>&1
echo "Built: $(pwd)/$BIN"
