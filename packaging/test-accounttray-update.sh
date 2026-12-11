#!/bin/bash
# Hermetic tests for packaging/accounttray-update.sh.
#
# Everything happens under one temp dir: fake bundles (a tiny compiled Mach-O,
# ad-hoc signed), zips packed the way hooks/install-post packs them, file:// sidecars,
# and a stub in place of /usr/bin/open that records instead of launching. The
# network, /Applications and the user's running AccountTray are never touched —
# the updater only ever signals pids whose executable is inside the temp target.
#
#   packaging/test-accounttray-update.sh        # needs clang (Xcode CLT)
#
# Assertions are single-quoted strings eval'd by check() after each run, so the
# variables inside them are read late on purpose.
# shellcheck disable=SC2016,SC2034
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
UPDATE="$HERE/accounttray-update.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/at-update-test.XXXXXX")"
RUNNING_PID=""
trap '[ -z "$RUNNING_PID" ] || kill -KILL "$RUNNING_PID" 2>/dev/null; rm -rf "$T"' EXIT

APPS="$T/Applications"
LOGS="$T/logs"
OPENED="$T/opened"
mkdir -p "$APPS" "$LOGS" "$T/src"

cat > "$T/open-stub" <<EOF
#!/bin/bash
echo "\$*" >> "$OPENED"
EOF
chmod +x "$T/open-stub"
export ACCOUNTTRAY_UPDATE_OPEN="$T/open-stub"

printf '#include <unistd.h>\nint main(void){for(;;)pause();}\n' > "$T/src/main.c"
/usr/bin/clang -o "$T/src/AccountTray" "$T/src/main.c"

pass=0 fail=0
ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
nok()  { fail=$((fail + 1)); echo "FAIL - $1"; sed 's/^/     | /' "$T/out" 2>/dev/null || true; }
check() { if eval "$2"; then ok "$1"; else nok "$1"; fi; }

# make_bundle DIR COMMIT [BUNDLE_ID] — COMMIT "" means a release build (no key)
make_bundle() {
  local b="$1/AccountTray.app"
  rm -rf "$b"
  mkdir -p "$b/Contents/MacOS"
  cp "$T/src/AccountTray" "$b/Contents/MacOS/AccountTray"
  cat > "$b/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${3:-dev.corevector.accounttray}</string>
  <key>CFBundleExecutable</key><string>AccountTray</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>5.1</string>
</dict></plist>
EOF
  [ -z "$2" ] || /usr/libexec/PlistBuddy -c "Add :ATSnapshotCommit string $2" "$b/Contents/Info.plist"
  /usr/bin/codesign -s - --force "$b" 2>/dev/null
}

# publish NAME COMMIT [SHA_OVERRIDE] [BUNDLE_ID] — writes $T/NAME.zip + $T/NAME.json
publish() {
  local d="$T/build-$1" sha
  mkdir -p "$d"
  make_bundle "$d" "$2" "${4:-}"
  /usr/bin/ditto -c -k --keepParent "$d/AccountTray.app" "$T/$1.zip"
  sha="${3:-$(/usr/bin/shasum -a 256 "$T/$1.zip" | cut -d' ' -f1)}"
  /usr/bin/jq -n --arg c "$2" --arg u "file://$T/$1.zip" --arg s "$sha" \
    '{version: "5.200", shortCommit: $c, commit: ($c + "0000"), assets: {zip: {url: $u, sha256: $s}}}' > "$T/$1.json"
}

run() {  # run MANIFEST_NAME [extra args] — sets RC
  RC=0
  "$UPDATE" --target-dir "$APPS" --log-dir "$LOGS" --manifest-url "file://$T/$1.json" "${@:2}" > "$T/out" 2>&1 || RC=$?
}

installed() { /usr/libexec/PlistBuddy -c "Print :ATSnapshotCommit" "$APPS/AccountTray.app/Contents/Info.plist" 2>/dev/null || echo none; }
leftovers() { find "$APPS" -mindepth 1 -maxdepth 1 -name '.AccountTray-update.*' | wc -l | tr -d ' '; }

publish good aaaa111
publish newer bbbb222
publish badsha cccc333 "$(printf '0%.0s' $(seq 64))"
publish wrongcommit dddd444
/usr/bin/jq '.shortCommit = "eeee555"' "$T/wrongcommit.json" > "$T/wrongcommit.tmp" && mv "$T/wrongcommit.tmp" "$T/wrongcommit.json"
publish wrongid ffff666 "" com.example.other

# Tampered: re-pack a signed bundle after editing a sealed file.
mkdir -p "$T/build-tampered"
make_bundle "$T/build-tampered" 9999777
printf 'x' >> "$T/build-tampered/AccountTray.app/Contents/MacOS/AccountTray"
/usr/bin/ditto -c -k --keepParent "$T/build-tampered/AccountTray.app" "$T/tampered.zip"
/usr/bin/jq -n --arg u "file://$T/tampered.zip" --arg s "$(/usr/bin/shasum -a 256 "$T/tampered.zip" | cut -d' ' -f1)" \
  '{version: "5.300", shortCommit: "9999777", assets: {zip: {url: $u, sha256: $s}}}' > "$T/tampered.json"

# 1. fresh install into an empty target; nothing was running, so nothing is opened
run good
check "fresh install exits 0"                     '[ $RC = 0 ]'
check "fresh install lands the snapshot"          '[ "$(installed)" = aaaa111 ]'
check "fresh install does not launch"             '[ ! -e "$OPENED" ]'
check "fresh install leaves no staging dir"       '[ "$(leftovers)" = 0 ]'

# 2. same commit again: a no-op that still leaves one terse ok line (#36)
before="$(wc -l < "$LOGS/update.log")"
run good
check "current run exits 0"                       '[ $RC = 0 ]'
check "current run writes exactly one log line"   '[ "$(wc -l < "$LOGS/update.log")" -eq $((before + 1)) ]'
check "current run logs a terse ok line"          'tail -n 1 "$LOGS/update.log" | grep -Eq "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} \[[0-9]+\] ok: already current aaaa111$"'
before="$(wc -l < "$LOGS/update.log")"
run good -v
check "current run logs with -v"                  'grep -q "current: .* aaaa111" "$T/out"'
check "-v logs the full line after the ok line"   '[ "$(wc -l < "$LOGS/update.log")" -eq $((before + 2)) ] && grep -q "ok: already current aaaa111" "$T/out"'

# 3. dry-run of a real update: verifies, changes nothing
run newer --dry-run
check "dry-run exits 0"                           '[ $RC = 0 ]'
check "dry-run keeps the installed build"         '[ "$(installed)" = aaaa111 ]'
check "dry-run reports it verified"               'grep -q "verified .*would swap" "$T/out"'
check "dry-run leaves no staging dir"             '[ "$(leftovers)" = 0 ]'

# 4. every verification failure leaves the installed bundle alone
for bad in badsha wrongcommit wrongid tampered; do
  run "$bad"
  check "$bad: exits 1"                           '[ $RC = 1 ]'
  check "$bad: installed build untouched"         '[ "$(installed)" = aaaa111 ]'
  check "$bad: installed bundle still verifies"   '/usr/bin/codesign --verify --strict "$APPS/AccountTray.app"'
  check "$bad: no staging dir left"               '[ "$(leftovers)" = 0 ]'
done
check "sha mismatch is logged"                    'grep -q "zip sha256 .* != sidecar" "$LOGS/update.log"'
check "tampered bundle is rejected by codesign"   'grep -q "codesign --verify rejected" "$LOGS/update.log"'

# 5. unreachable sidecar
run does-not-exist
check "missing sidecar exits 1"                   '[ $RC = 1 ]'
check "missing sidecar leaves install alone"      '[ "$(installed)" = aaaa111 ]'

# 6. a running installed build is stopped by pid and the new one opened
"$APPS/AccountTray.app/Contents/MacOS/AccountTray" &
RUNNING_PID=$!
disown "$RUNNING_PID"   # no "Terminated" job notice when the updater kills it
# A second copy elsewhere, same executable name: a dev build or another install.
mkdir -p "$T/elsewhere"
make_bundle "$T/elsewhere" aaaa111
"$T/elsewhere/AccountTray.app/Contents/MacOS/AccountTray" &
OTHER_PID=$!
disown "$OTHER_PID"
trap '[ -z "$RUNNING_PID" ] || kill -KILL "$RUNNING_PID" 2>/dev/null; kill -KILL "$OTHER_PID" 2>/dev/null; rm -rf "$T"' EXIT
sleep 0.5
run newer
check "another copy with the same name survives"  'kill -0 $OTHER_PID 2>/dev/null'
check "update over a running app exits 0"         '[ $RC = 0 ]'
check "update lands the new snapshot"             '[ "$(installed)" = bbbb222 ]'
check "old pid was terminated"                    '! kill -0 $RUNNING_PID 2>/dev/null'
check "new bundle was opened once"                '[ "$(cat "$OPENED" 2>/dev/null)" = "$APPS/AccountTray.app" ]'
check "restart is logged with the pid"            'grep -q "stopped pids \[$RUNNING_PID\]" "$LOGS/update.log"'
check "update leaves no staging dir"              '[ "$(leftovers)" = 0 ]'
RUNNING_PID=""
rm -f "$OPENED"

# 7. a release build (no ATSnapshotCommit) is replaced by the snapshot
make_bundle "$APPS" ""
run good
check "release build is replaced"                 '[ $RC = 0 ] && [ "$(installed)" = aaaa111 ]'
check "release build is named in the log"         'grep -q "release build 5.1 (no ATSnapshotCommit)" "$LOGS/update.log"'

# 8. --force reinstalls the current commit
run good --force
check "--force reinstalls"                        '[ $RC = 0 ] && grep -q "installed snapshot aaaa111" "$T/out"'

# 9. the lock: a live owner blocks, a dead one is reclaimed
mkdir "$LOGS/update.lock"
sleep 60 & holder=$!
echo "$holder" > "$LOGS/update.lock/pid"
run newer
check "held lock exits 3"                         '[ $RC = 3 ]'
check "held lock changes nothing"                 '[ "$(installed)" = aaaa111 ]'
kill "$holder"; wait "$holder" 2>/dev/null || true
run newer
check "stale lock is reclaimed"                   '[ $RC = 0 ] && [ "$(installed)" = bbbb222 ]'
check "lock is released after a run"              '[ ! -e "$LOGS/update.lock" ]'

# 10. an unwritable target directory fails before touching anything, and says so
mkdir -p "$T/ro"
chmod 555 "$T/ro"
RC=0
"$UPDATE" --target-dir "$T/ro" --log-dir "$LOGS" --manifest-url "file://$T/good.json" > "$T/out" 2>&1 || RC=$?
chmod 755 "$T/ro"
check "unwritable target exits 1"                 '[ $RC = 1 ]'
check "unwritable target is logged"               'grep -q "could not create a staging dir" "$LOGS/update.log"'

# 11. bad usage
run good --bogus
check "unknown flag exits 2"                      '[ $RC = 2 ]'

# 12. no sidecar URL: a usage error, not a failed run, so update.log and the lock stay untouched
before="$(wc -l < "$LOGS/update.log")"
RC=0
env -u ACCOUNTTRAY_UPDATE_MANIFEST_URL "$UPDATE" --target-dir "$APPS" --log-dir "$LOGS" > "$T/out" 2>&1 || RC=$?
check "missing manifest URL exits 2"              '[ $RC = 2 ]'
check "missing manifest URL names flag and env"   'grep -q -- "--manifest-url" "$T/out" && grep -q ACCOUNTTRAY_UPDATE_MANIFEST_URL "$T/out"'
check "missing manifest URL writes no log line"   '[ "$(wc -l < "$LOGS/update.log")" -eq $before ]'
check "missing manifest URL leaves no lock"       '[ ! -e "$LOGS/update.lock" ]'
RC=0
ACCOUNTTRAY_UPDATE_MANIFEST_URL="file://$T/good.json" "$UPDATE" --target-dir "$APPS" --log-dir "$LOGS" > "$T/out" 2>&1 || RC=$?
check "manifest URL from the environment works"   '[ $RC = 0 ] && grep -q "aaaa111" "$T/out"'

# 13. jq: a missing one is a usage error naming the override; the override is used
run good
before="$(wc -l < "$LOGS/update.log")"
RC=0
ACCOUNTTRAY_UPDATE_JQ="$T/no-jq" "$UPDATE" --target-dir "$APPS" --log-dir "$LOGS" --manifest-url "file://$T/good.json" > "$T/out" 2>&1 || RC=$?
check "missing jq exits 2"                        '[ $RC = 2 ]'
check "missing jq names ACCOUNTTRAY_UPDATE_JQ"     'grep -q ACCOUNTTRAY_UPDATE_JQ "$T/out"'
check "missing jq writes no log line"             '[ "$(wc -l < "$LOGS/update.log")" -eq $before ]'
RC=0
ACCOUNTTRAY_UPDATE_JQ=/usr/bin/jq "$UPDATE" --target-dir "$APPS" --log-dir "$LOGS" --manifest-url "file://$T/good.json" > "$T/out" 2>&1 || RC=$?
check "ACCOUNTTRAY_UPDATE_JQ is honoured"          '[ $RC = 0 ]'

echo "# $pass passed, $fail failed"
[ "$fail" = 0 ]
