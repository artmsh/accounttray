#!/bin/bash
# accounttray-update — install a snapshot build into /Applications.
#
# Reads a snapshot.json sidecar from --manifest-url (or
# ACCOUNTTRAY_UPDATE_MANIFEST_URL); there is no default, because nothing
# publishes one. hooks/install-post builds the sidecar for the AccountTray.app
# the local install hook just built and passes it as a file:// URL; it can also
# be run by hand. One run:
#
#   1. fetch snapshot.json; if its shortCommit equals the installed bundle's
#      ATSnapshotCommit, log one terse "ok" line and exit 0 (the common case);
#   2. download the zip, check its sha256 against the sidecar, `ditto -x -k` it
#      into a staging dir next to the target, and `codesign --verify` the result;
#   3. swap: installed bundle aside, new bundle in (two renames in one
#      directory), then delete the old one; strip quarantine;
#   4. if the OLD bundle was running, terminate exactly those pids and open the
#      new bundle. If it was not running, it stays not running: a user who quit
#      the app is not overruled by a background job.
#
# Any failure before step 3 leaves the installed app untouched; a failure inside
# step 3 puts the old bundle back. Every failure exits non-zero; for a remote
# sidecar, a sha mismatch or a 404 usually means the zip was replaced between
# the two fetches, and the next run picks up the finished one.
#
# Constraints this file is written against:
#   * /bin/bash is 3.2 and a hook's or launchd's PATH is minimal, so no bash-4
#     syntax and the tools that matter are called by absolute path (a brew curl
#     or jq on an interactive PATH must not change behaviour between runs). jq
#     is the exception: /usr/bin/jq exists only from macOS 15, so an older
#     system names its own with ACCOUNTTRAY_UPDATE_JQ.
#   * TLS is verified for an https:// sidecar. ACCOUNTTRAY_UPDATE_INSECURE=1
#     adds -k for a server whose CA this machine does not trust; the sha256
#     still binds the zip to the sidecar, but then nothing binds the sidecar to
#     the server.
#   * Never quit AccountTray by name: an `osascript ... quit` or `killall` hits
#     every instance, dev builds included (wiki: Quits are not crashes). Only
#     pids whose executable path is exactly <target>/Contents/MacOS/AccountTray
#     are signalled.
#   * Signing: ad-hoc and stably-signed bundles both pass `codesign --verify
#     --strict`; `spctl` would reject ad-hoc outright, so it is not used. A
#     change of signing identity is logged, not blocked (see the signer check).
#   * Identity is ATSnapshotCommit, never CFBundleVersion: the commit count in
#     the latter goes backwards on a force-push (packaging/bundle.sh).
set -euo pipefail

readonly APP_NAME="AccountTray"
readonly BUNDLE_ID="dev.corevector.accounttray"

CURL=/usr/bin/curl
JQ="${ACCOUNTTRAY_UPDATE_JQ:-/usr/bin/jq}"
PLISTBUDDY=/usr/libexec/PlistBuddy
DITTO=/usr/bin/ditto
SHASUM=/usr/bin/shasum
CODESIGN=/usr/bin/codesign
XATTR=/usr/bin/xattr
OPEN="${ACCOUNTTRAY_UPDATE_OPEN:-/usr/bin/open}"

TARGET_DIR="${ACCOUNTTRAY_UPDATE_TARGET_DIR:-/Applications}"
MANIFEST_URL="${ACCOUNTTRAY_UPDATE_MANIFEST_URL:-}"
LOG_DIR="${ACCOUNTTRAY_UPDATE_LOG_DIR:-$HOME/Library/Application Support/AccountTray}"
DRY_RUN=0
FORCE=0
RELAUNCH=1
VERBOSE=0

usage() {
  cat <<EOF
Usage: accounttray-update [options]

Install the AccountTray snapshot a snapshot.json sidecar names into
<target-dir>/$APP_NAME.app.

  --manifest-url URL  read the sidecar from URL (https:// or file://); required
  --target-dir DIR    install into DIR instead of /Applications
  --log-dir DIR       write update.log into DIR (default ~/Library/Application Support/AccountTray)
  --dry-run           download and verify, but do not swap, stop or launch anything
  --force             reinstall even when the installed commit is current
  --no-relaunch       never stop or start the app, even if it was running
  -v, --verbose       also log the no-op "already current" runs in full
  -h, --help          this text

Environment: ACCOUNTTRAY_UPDATE_TARGET_DIR, _MANIFEST_URL, _LOG_DIR mirror the
flags; ACCOUNTTRAY_UPDATE_INSECURE=1 passes -k to curl; ACCOUNTTRAY_UPDATE_JQ
names jq where /usr/bin/jq is missing (macOS 14 and earlier).
Exit status: 0 = current or updated, 1 = failed (installed app untouched),
2 = usage, 3 = another run holds the lock.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target-dir)   TARGET_DIR="${2:?--target-dir needs a value}"; shift 2 ;;
    --manifest-url) MANIFEST_URL="${2:?--manifest-url needs a value}"; shift 2 ;;
    --log-dir)      LOG_DIR="${2:?--log-dir needs a value}"; shift 2 ;;
    --dry-run)      DRY_RUN=1; shift ;;
    --force)        FORCE=1; shift ;;
    --no-relaunch)  RELAUNCH=0; shift ;;
    -v|--verbose)   VERBOSE=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *)              echo "accounttray-update: unknown argument '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

# Checked before the log dir and the lock exist: a usage error is not a failed
# run, and a FAILED line here would count towards the stalled-updater mark
# (UpdateLogHealth).
if [ -z "$MANIFEST_URL" ]; then
  echo "accounttray-update: no sidecar to read; pass --manifest-url URL or set ACCOUNTTRAY_UPDATE_MANIFEST_URL" >&2
  exit 2
fi
if [ ! -x "$JQ" ]; then
  echo "accounttray-update: $JQ is not an executable jq (macOS ships /usr/bin/jq from 15); set ACCOUNTTRAY_UPDATE_JQ" >&2
  exit 2
fi

TARGET_DIR="${TARGET_DIR%/}"
TARGET="$TARGET_DIR/$APP_NAME.app"
TARGET_EXEC="$TARGET/Contents/MacOS/$APP_NAME"
LOG="$LOG_DIR/update.log"
LOCK="$LOG_DIR/update.lock"

mkdir -p "$LOG_DIR"

log() {
  local line tag=""
  [ "$DRY_RUN" = 0 ] || tag=" (dry-run)"
  line="$(date '+%Y-%m-%d %H:%M:%S') [$$]$tag $*"
  echo "$line" >> "$LOG"
  echo "$line"
}

die() {
  log "FAILED: $* — installed app left as it was"
  exit 1
}

# ── Lock ─────────────────────────────────────────────────────────────────────
# No flock(1) on macOS. mkdir is atomic; the pid inside lets a run reclaim a lock
# whose owner died (a SIGKILLed run never reaches its trap).
acquire_lock() {
  if mkdir "$LOCK" 2>/dev/null; then
    echo $$ > "$LOCK/pid"
    return 0
  fi
  local owner
  owner="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
    echo "accounttray-update: run $owner is still in progress" >&2
    exit 3
  fi
  log "reclaiming stale lock (owner ${owner:-unknown} is gone)"
  rm -rf "$LOCK"
  mkdir "$LOCK" 2>/dev/null || { echo "accounttray-update: lost the lock race" >&2; exit 3; }
  echo $$ > "$LOCK/pid"
}

STAGE=""
# shellcheck disable=SC2329  # invoked from the EXIT traps
cleanup() {
  [ -z "$STAGE" ] || rm -rf "$STAGE"
  rm -rf "$LOCK"
}

acquire_lock
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# ── Helpers ──────────────────────────────────────────────────────────────────
fetch() {  # fetch URL FILE
  local k=""
  [ "${ACCOUNTTRAY_UPDATE_INSECURE:-0}" = 1 ] && k="-k"
  # shellcheck disable=SC2086  # $k is empty or a single flag
  "$CURL" -fsSL $k --retry 2 --connect-timeout 15 --max-time 600 -o "$2" "$1"
}

plist_get() {  # plist_get BUNDLE KEY — empty (not an error) when missing
  "$PLISTBUDDY" -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true
}

signer_of() {  # "adhoc", the leaf Authority, or "unsigned"
  local info
  info="$("$CODESIGN" -dvv "$1" 2>&1)" || { echo unsigned; return; }
  case "$info" in
    *"Signature=adhoc"*) echo adhoc ;;
    *) printf '%s\n' "$info" | sed -n 's/^Authority=//p' | head -n 1 ;;
  esac
}

# Pids running THIS bundle's executable. `ps -o comm` is the full executable
# path on macOS; comparing it exactly is what keeps a dev build, a nix-store
# copy or a second install out of reach.
running_pids() {
  /bin/ps -axo pid=,comm= | while read -r pid path; do
    [ "$path" = "$TARGET_EXEC" ] && echo "$pid"
  done
  return 0
}

verify_bundle() {  # verify_bundle BUNDLE EXPECTED_SHORT_COMMIT
  local b="$1" want="$2" id commit
  [ -x "$b/Contents/MacOS/$APP_NAME" ] || die "no executable in the downloaded bundle"
  id="$(plist_get "$b" CFBundleIdentifier)"
  [ "$id" = "$BUNDLE_ID" ] || die "downloaded bundle id is '$id', expected $BUNDLE_ID"
  commit="$(plist_get "$b" ATSnapshotCommit)"
  [ "$commit" = "$want" ] || die "downloaded bundle is snapshot '$commit', sidecar says '$want'"
  "$CODESIGN" --verify --deep --strict "$b" 2>>"$LOG" || die "codesign --verify rejected the downloaded bundle"
}

# ── 1. Is there anything to do? ──────────────────────────────────────────────
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/accounttray-update.XXXXXX")"
fetch "$MANIFEST_URL" "$STAGE/snapshot.json" || die "could not fetch $MANIFEST_URL"

SHORT="$("$JQ" -er '.shortCommit' "$STAGE/snapshot.json")" || die "snapshot.json has no shortCommit"
VERSION="$("$JQ" -er '.version' "$STAGE/snapshot.json")"    || die "snapshot.json has no version"
ZIP_URL="$("$JQ" -er '.assets.zip.url' "$STAGE/snapshot.json")" || die "snapshot.json has no assets.zip.url"
ZIP_SHA="$("$JQ" -er '.assets.zip.sha256' "$STAGE/snapshot.json")" || die "snapshot.json has no assets.zip.sha256"
case "$SHORT" in ''|*[!0-9a-f]*) die "snapshot.json shortCommit '$SHORT' is not a hex sha" ;; esac
case "$ZIP_SHA" in *[!0-9a-f]*) die "snapshot.json zip sha256 is not hex" ;; esac
[ "${#ZIP_SHA}" = 64 ] || die "snapshot.json zip sha256 is not 64 hex digits"

INSTALLED=""
if [ -d "$TARGET" ]; then
  # A release build carries no ATSnapshotCommit (bundle.sh without
  # SNAPSHOT_COMMIT), so it reads as "not current" and is replaced.
  INSTALLED="$(plist_get "$TARGET" ATSnapshotCommit)"
fi

if [ -n "$INSTALLED" ] && [ "$INSTALLED" = "$SHORT" ] && [ "$FORCE" = 0 ]; then
  # Always one line, so update.log ends in a success after a good run: the app reads the
  # tail of this log and flags the updater as stalled after three FAILED runs in a row
  # (UpdateLogHealth, #36). A silent no-op would leave that mark up until the next install.
  log "ok: already current $SHORT"
  [ "$VERBOSE" = 1 ] && log "current: $TARGET is snapshot $SHORT ($VERSION)"
  exit 0
fi

if [ ! -d "$TARGET" ]; then
  FROM="nothing installed"
elif [ -n "$INSTALLED" ]; then
  FROM="snapshot $INSTALLED ($(plist_get "$TARGET" CFBundleVersion))"
else
  FROM="release build $(plist_get "$TARGET" CFBundleVersion) (no ATSnapshotCommit)"
fi
log "update: $TARGET from $FROM to snapshot $SHORT ($VERSION)"

# ── 2. Download and verify, entirely outside the installed bundle ───────────
fetch "$ZIP_URL" "$STAGE/app.zip" || die "could not download $ZIP_URL"
GOT_SHA="$("$SHASUM" -a 256 "$STAGE/app.zip" | cut -d' ' -f1)"
[ "$GOT_SHA" = "$ZIP_SHA" ] || die "zip sha256 $GOT_SHA != sidecar $ZIP_SHA (mid-republish or tampered)"

mkdir -p "$TARGET_DIR" 2>>"$LOG" || die "could not create $TARGET_DIR"
# Unpacked next to the target, not in $TMPDIR, so the swap below is a rename
# inside one directory rather than a cross-volume copy. Even --dry-run creates
# (and removes) this dir, which is what proves the target is writable.
UNPACK="$(mktemp -d "$TARGET_DIR/.$APP_NAME-update.XXXXXX" 2>>"$LOG")" \
  || die "could not create a staging dir in $TARGET_DIR (not writable?)"
# Removed by the EXIT trap together with $STAGE; after a successful swap it
# holds only the old bundle.
trap 'rm -rf "$UNPACK"; cleanup' EXIT
# ditto, not unzip: `ditto -c -k --keepParent` stores xattrs as AppleDouble
# entries that only ditto folds back; unzip leaves them as ._* files inside the
# bundle, which then fails codesign --verify.
"$DITTO" -x -k "$STAGE/app.zip" "$UNPACK" || die "ditto could not unpack the zip"
NEW="$UNPACK/$APP_NAME.app"
[ -d "$NEW" ] || die "zip does not contain $APP_NAME.app at its top level"
verify_bundle "$NEW" "$SHORT"
"$XATTR" -dr com.apple.quarantine "$NEW" 2>/dev/null || true

if [ -d "$TARGET" ]; then
  OLD_SIGNER="$(signer_of "$TARGET")"
  NEW_SIGNER="$(signer_of "$NEW")"
  # Not a gate: the ad-hoc -> stable switch (#22) must go through, and a
  # deliberate identity change must not strand the machine on an old build. But
  # moving off a stable identity costs a Keychain prompt per item, so say so.
  [ "$OLD_SIGNER" = "$NEW_SIGNER" ] || log "note: signing identity changes '$OLD_SIGNER' -> '$NEW_SIGNER'; Keychain may re-prompt"
fi

if [ "$DRY_RUN" = 1 ]; then
  pids="$(running_pids | tr '\n' ' ')"
  log "verified $NEW; would swap into $TARGET and restart pids [${pids% }]"
  exit 0
fi

# ── 3. Swap ──────────────────────────────────────────────────────────────────
# Captured before the swap: after the rename the process still reports its
# original path, but nothing guarantees that across OS releases.
PIDS=""
[ "$RELAUNCH" = 1 ] && PIDS="$(running_pids | tr '\n' ' ')"

if [ -d "$TARGET" ]; then
  mv "$TARGET" "$UNPACK/old.app" || die "could not move $TARGET aside"
fi
if ! mv "$NEW" "$TARGET"; then
  [ -d "$UNPACK/old.app" ] && mv "$UNPACK/old.app" "$TARGET"
  die "could not move the new bundle into place (old bundle restored)"
fi
log "installed snapshot $SHORT ($VERSION) at $TARGET"

# ── 4. Relaunch what was running, and only that ─────────────────────────────
if [ -n "$PIDS" ]; then
  for pid in $PIDS; do kill -TERM "$pid" 2>/dev/null || true; done
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    alive=""
    for pid in $PIDS; do kill -0 "$pid" 2>/dev/null && alive="$alive $pid"; done
    [ -z "$alive" ] && break
    sleep 1
  done
  for pid in $alive; do kill -KILL "$pid" 2>/dev/null || true; done
  if ! "$OPEN" "$TARGET"; then
    log "FAILED: snapshot $SHORT is installed, but could not relaunch $TARGET"
    exit 1
  fi
  log "restarted: stopped pids [${PIDS% }], opened $TARGET"
elif [ "$RELAUNCH" = 1 ]; then
  log "not running before the update; left stopped"
fi
exit 0
