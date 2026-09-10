#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Stamp the version into the bundle.
#
# CFBundleShortVersionString is the human-facing marketing version and is always
# the single integer from VERSION — for released and snapshot builds alike.
#
# CFBundleVersion is the build identifier. It defaults to VERSION, so a versioned
# release build is byte-identical to what this script has always produced, and can
# be overridden with BUILD_ID for a rolling snapshot build. macOS requires it to be
# a period-separated list of integers, so the snapshot workflow passes
# "$VER.$(git rev-list --count HEAD)" (e.g. 4.318) rather than something like
# "4+g2ed4ef6", which is invalid and misread by the loader. That form is also
# ordered: under normal history the commit count only grows on main, and a VERSION
# bump raises the leading component — do not swap in a hash here. It is not
# strictly monotonic, though: a force-push that rewinds main lowers the count, so
# do not build an updater comparison on it. The unambiguous identity of a build is
# ATSnapshotCommit (and snapshot.json's `commit`), not this number.
VER="$(cat VERSION 2>/dev/null || echo 1)"
BUILD_ID="${BUILD_ID:-$VER}"
case "$BUILD_ID" in
  ''|*[!0-9.]*|.*|*.|*..*)
    echo "BUILD_ID must be period-separated integers (got '$BUILD_ID')" >&2; exit 1 ;;
esac

swift build -c release
APP="AccountTray.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/AccountTray "$APP/Contents/MacOS/AccountTray"
cp packaging/Info.plist "$APP/Contents/Info.plist"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_ID" "$APP/Contents/Info.plist"

# SNAPSHOT_COMMIT: the short sha a rolling snapshot was built from. Only snapshot
# builds set it; a versioned release leaves the key out of the bundle altogether,
# which is exactly how the app distinguishes the two (AccountTrayCore
# .displayVersion) even though they share a CFBundleShortVersionString.
if [ -n "${SNAPSHOT_COMMIT:-}" ]; then
  /usr/libexec/PlistBuddy -c "Add :ATSnapshotCommit string $SNAPSHOT_COMMIT" "$APP/Contents/Info.plist"
fi

# CODESIGN_IDENTITY: "-" (ad-hoc, default, local dev) or a "Developer ID
# Application: NAME (TEAMID)" identity for notarizable, distributable builds.
IDENTITY="${CODESIGN_IDENTITY:--}"
codesign -s "$IDENTITY" --force --options runtime --timestamp "$APP"
echo "built $APP (v$VER, build $BUILD_ID${SNAPSHOT_COMMIT:+, snapshot $SNAPSHOT_COMMIT}, signed: $IDENTITY)"
