#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="AccountTray.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/AccountTray "$APP/Contents/MacOS/AccountTray"
cp packaging/Info.plist "$APP/Contents/Info.plist"

# Stamp the single-integer version (VERSION file) into the bundle.
VER="$(cat VERSION 2>/dev/null || echo 1)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VER" "$APP/Contents/Info.plist"

codesign -s - --force --options runtime "$APP"
echo "built $APP (v$VER)"
