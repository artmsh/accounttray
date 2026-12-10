#!/usr/bin/env bash
# Print the path to an isolated bundle for docs/e2e-scenarios.md.
set -euo pipefail
cd "$(dirname "$0")/.."

available_kib() { df -k /System/Volumes/Data | awk 'NR==2 {print $4}'; }
before=$(available_kib)
sleep 3
after=$(available_kib)
# Allow for a cold SwiftPM build and for space to keep falling during it.
fall=$((before > after ? before - after : 0))
if (( after - 10 * fall - 1153434 < 5242880 )); then
    echo "blocked: ENOSPC" >&2
    exit 1
fi
# SWIFT_BUILD_FLAGS can carry --disable-sandbox in a sandboxed agent shell.
# shellcheck disable=SC2086
swift build ${SWIFT_BUILD_FLAGS:-} >&2

scratch=$(mktemp -d "${TMPDIR:-/tmp}/accounttray-qa.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
app="$scratch/AccountTray QA.app"
mkdir -p "$app/Contents/MacOS" "$scratch/state/.claude/projects/qa"
cp .build/debug/AccountTray "$app/Contents/MacOS/"
plist="$app/Contents/Info.plist"
cp packaging/Info.plist "$plist"
plutil -replace CFBundleName -string 'AccountTray QA' "$plist"
plutil -replace CFBundleDisplayName -string 'AccountTray QA' "$plist"
plutil -replace CFBundleIdentifier -string dev.corevector.accounttray.qa "$plist"
plutil -replace CFBundleURLTypes -xml '<array><dict>
  <key>CFBundleURLName</key><string>dev.corevector.accounttray.qa</string>
  <key>CFBundleURLSchemes</key><array><string>accounttray-qa</string></array>
</dict></array>' "$plist"
plutil -remove CFBundleIconFile "$plist"
plutil -insert LSEnvironment -xml '<dict/>' "$plist"
plutil -insert LSEnvironment.ACCOUNTTRAY_TEST_HOME -string "$scratch/state" "$plist"

# One synthetic session falling outside 7 days and inside 30 days.
stamp=$(date -u -v-15d '+%Y-%m-%dT%H:%M:%SZ')
cat > "$scratch/state/.claude/projects/qa/fixture.jsonl" <<JSON
{"type":"assistant","timestamp":"$stamp","message":{"id":"qa","model":"claude-opus-5","content":[],"usage":{"input_tokens":1200,"output_tokens":300}}}
JSON
codesign --force --sign - "$app" >&2
codesign --verify --strict "$app"
trap - EXIT HUP INT TERM
printf '%s\n' "$app"
