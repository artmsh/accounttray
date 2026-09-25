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

# SWIFT_BUILD_FLAGS (optional, word-split): extra `swift build` flags. The Nix
# from-source build passes --disable-sandbox, because SwiftPM's own sandbox-exec
# around manifest compilation fails inside a Nix builder ("sandbox_apply:
# Operation not permitted"). Empty everywhere else.
# shellcheck disable=SC2086
swift build -c release ${SWIFT_BUILD_FLAGS:-}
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

# CODESIGN_IDENTITY: "-" (ad-hoc, default, local dev), or a stable identity —
# by SHA-1 or by name — such as "Apple Development: NAME (TEAMID)" (snapshots:
# a code identity that survives updates, so Keychain "Always Allow" sticks) or
# "Developer ID Application: NAME (TEAMID)" (notarizable releases). Prefer the
# SHA-1: `security find-identity -v -p codesigning` lists it, and a name matching
# two certs (an old and a renewed one) is refused as ambiguous.
# CODESIGN_KEYCHAIN (optional): restrict the identity lookup to this keychain —
# packaging/with-signing-keychain.sh sets it to its throwaway one. (It narrows
# the search only; codesign still needs that keychain on the search list.)
IDENTITY="${CODESIGN_IDENTITY:--}"
KEYCHAIN_ARGS=()
[ -n "${CODESIGN_KEYCHAIN:-}" ] && KEYCHAIN_ARGS=(--keychain "$CODESIGN_KEYCHAIN")
/usr/bin/codesign -s "$IDENTITY" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --options runtime --timestamp "$APP"
/usr/bin/codesign --verify --strict "$APP"
# The designated requirement is the code identity Keychain ACLs and TCC grants
# are matched against; logging it makes "did the identity change?" a diff of two
# build logs. Ad-hoc prints a cdhash here, which changes with every build.
/usr/bin/codesign -d -r- "$APP" 2>&1 | grep 'designated =>' || true
echo "built $APP (v$VER, build $BUILD_ID${SNAPSHOT_COMMIT:+, snapshot $SNAPSHOT_COMMIT}, signed: $IDENTITY)"
