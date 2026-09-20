#!/bin/bash
# Install or remove the snapshot auto-updater (packaging/accounttray-update.sh).
#
#   packaging/accounttray-update-agent.sh install [--no-load]
#   packaging/accounttray-update-agent.sh uninstall
#   packaging/accounttray-update-agent.sh status
#
# install: symlinks the updater to ~/.local/bin/accounttray-update, renders the
# LaunchAgent template into ~/Library/LaunchAgents and bootstraps it into the GUI
# domain (RunAtLoad, so the first check happens immediately). --no-load writes
# the files but leaves launchd alone. Run it from the checkout you keep: the
# symlink points into it, so deleting that checkout breaks the agent.
# uninstall: boots the agent out and removes the plist and the symlink. The
# installed /Applications/AccountTray.app and the logs are left in place.
set -euo pipefail

readonly LABEL="dev.corevector.accounttray.update"
HERE="$(cd "$(dirname "$0")" && pwd -P)"
SRC="$HERE/accounttray-update.sh"
TEMPLATE="$HERE/$LABEL.plist"
BIN_DIR="$HOME/.local/bin"
LINK="$BIN_DIR/accounttray-update"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
# Not ~/Library/Logs: a disk cleaner swept that tree on 2026-09-20, taking update.log
# with it (see issue #24). Must stay in step with accounttray-update.sh's own default,
# which this script never passes explicitly.
LOG_DIR="$HOME/Library/Application Support/AccountTray"
DOMAIN="gui/$(id -u)"

install_agent() {
  local load=1
  [ "${1:-}" = "--no-load" ] && load=0
  case "$SRC" in
    */.claude/worktrees/*) echo "warning: $SRC is inside a temporary worktree; the symlink will break when it is removed" >&2 ;;
  esac
  mkdir -p "$BIN_DIR" "$(dirname "$AGENT")" "$LOG_DIR"
  ln -sfn "$SRC" "$LINK"
  echo "linked $LINK -> $SRC"

  # | as the sed delimiter: both values are paths. A path containing | or & is
  # refused rather than half-substituted.
  case "$LINK$LOG_DIR" in *'|'*|*'&'*) echo "refusing: \$HOME contains | or &" >&2; exit 1 ;; esac
  sed -e "s|__UPDATER__|$LINK|" -e "s|__LOG_DIR__|$LOG_DIR|" "$TEMPLATE" > "$AGENT.tmp"
  /usr/bin/plutil -lint "$AGENT.tmp" >/dev/null
  mv "$AGENT.tmp" "$AGENT"
  echo "wrote $AGENT"

  if [ "$load" = 1 ]; then
    # bootout first so a re-install picks up a changed plist.
    /bin/launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    /bin/launchctl bootstrap "$DOMAIN" "$AGENT"
    echo "loaded $LABEL; log: $LOG_DIR/update.log"
  else
    echo "not loaded (--no-load); load with: launchctl bootstrap $DOMAIN $AGENT"
  fi
}

uninstall_agent() {
  /bin/launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null && echo "unloaded $LABEL" || true
  rm -f "$AGENT" && echo "removed $AGENT"
  # Only our own link: a hand-made script of the same name is not ours to delete.
  if [ -L "$LINK" ]; then
    case "$(readlink "$LINK")" in
      */accounttray-update.sh) rm -f "$LINK"; echo "removed $LINK" ;;
      *) echo "left $LINK: it does not point at accounttray-update.sh" >&2 ;;
    esac
  fi
}

status_agent() {
  if /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    /bin/launchctl print "$DOMAIN/$LABEL" | grep -E '^\s*(state|last exit code|run interval|runs) ='
  else
    echo "$LABEL is not loaded"
  fi
  [ -L "$LINK" ] && echo "$LINK -> $(readlink "$LINK")"
  # Name the file even when it is missing: the logs moved out of ~/Library/Logs, and a silent
  # status would leave a reader tailing the old, swept path (issue #24). A loaded agent that
  # predates the move still writes update.stderr.log there until install is re-run.
  echo "log: $LOG_DIR/update.log"
  [ -f "$LOG_DIR/update.log" ] && tail -n 5 "$LOG_DIR/update.log"
  return 0
}

case "${1:-}" in
  install)   shift; install_agent "$@" ;;
  uninstall) uninstall_agent ;;
  status)    status_agent ;;
  *) echo "usage: $0 install [--no-load] | uninstall | status" >&2; exit 2 ;;
esac
