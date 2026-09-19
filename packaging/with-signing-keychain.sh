#!/usr/bin/env bash
# Run a command (normally ./packaging/bundle.sh) with a stable code-signing
# identity imported from a base64 .p12, or ad-hoc when none is provided.
#
#   P12_BASE64=… P12_PASSWORD=… ./packaging/with-signing-keychain.sh ./packaging/bundle.sh
#
# With both variables set, the .p12 is imported into a throwaway keychain that
# exists only for the lifetime of the command, and the command runs with
# CODESIGN_IDENTITY (the identity's SHA-1, never its name) and CODESIGN_KEYCHAIN
# exported. With either one empty it prints a loud warning and runs the command
# ad-hoc, which is how every build worked before #22.
#
# Why this shape, on this runner: the `mac` runner is a LaunchAgent running as
# the same user as the desktop session, so anything left behind lands in the
# user's real environment. Hence:
#   * the keychain has to be on the user's search list while codesign runs —
#     `codesign --keychain` alone answers "no identity found" for a keychain
#     that is not on it (checked on macOS 26) — so the list is captured first
#     and put back exactly by the EXIT trap. ci.yml's original import prepended
#     `build.keychain` and never restored anything, which on this runner means
#     the user's live search list grows a dangling entry on every run;
#   * the keychain is deleted by the same trap, so a failed build cleans up too,
#     without a step-level `if: always()`. Entries left by a run that was
#     SIGKILLed (no trap) are pruned from the captured list on the next run;
#   * the .p12 is decoded into a private temp dir and removed straight after
#     the import, and never outlives this one process.
#
# The identity is addressed by SHA-1 because a keychain can legitimately hold
# two identities with the same name — the login keychain here holds two
# "Apple Development: …" certs — and `codesign -s <name>` refuses an ambiguous
# name. The designated requirement of an Apple Development / Developer ID
# signature pins the leaf CN, not the cert, so a renewed cert with the same
# name keeps the same code identity (see the "Signing and release safety" wiki).
#
# IDENTITY_MATCH (optional): substring the identity name must contain, e.g.
# "Developer ID Application". A secret holding the wrong kind of cert then
# fails the build instead of silently shipping a different code identity.
set -euo pipefail

[ "$#" -gt 0 ] || { echo "usage: $0 <command> [args…]" >&2; exit 2; }

if [ -z "${P12_BASE64:-}" ] || [ -z "${P12_PASSWORD:-}" ]; then
  # `::warning::` surfaces as an annotation on the run; the plain lines are for
  # anyone reading the raw log.
  echo "::warning::No signing .p12 provided — this build is AD-HOC signed. Every install gets a new code identity and re-prompts for each Keychain item."
  echo "############################################################"
  echo "## AD-HOC SIGNING: signing secrets absent, CODESIGN_IDENTITY=-"
  echo "############################################################"
  CODESIGN_IDENTITY=- exec "$@"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/at-signing.XXXXXX")"
KEYCHAIN="$WORK/signing.keychain-db"
# One path per line, quotes stripped, minus leftovers of earlier runs.
SEARCH_LIST=()
while IFS= read -r kc; do
  case "$kc" in */at-signing.*) continue ;; esac
  SEARCH_LIST+=("$kc")
done < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"[[:space:]]*$/\1/')
cleanup() {
  security list-keychains -d user -s ${SEARCH_LIST[@]+"${SEARCH_LIST[@]}"} || true
  security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
# A cancelled run is signalled; turn that into an exit so the EXIT trap runs.
trap 'exit 130' INT
trap 'exit 143' TERM HUP

KEYCHAIN_PW="$(openssl rand -base64 24)"
security create-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"

( umask 077; printf '%s' "$P12_BASE64" | base64 --decode > "$WORK/cert.p12" )
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$WORK/cert.p12"
# Without this, the first codesign against the imported key raises a
# SecurityAgent "allow access" dialog — which on a headless run just hangs.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PW" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" ${SEARCH_LIST[@]+"${SEARCH_LIST[@]}"}

# No -v: a self-signed identity is untrusted and -v would hide it. An expired or
# otherwise unusable cert still fails loudly, in codesign, below.
IDENTITIES="$(security find-identity -p codesigning "$KEYCHAIN" \
  | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "(.*)".*$/\1 \2/p' | sort -u)"
[ -n "$IDENTITIES" ] || { echo "no code-signing identity in the provided .p12" >&2; exit 1; }
if [ -n "${IDENTITY_MATCH:-}" ]; then
  IDENTITIES="$(printf '%s\n' "$IDENTITIES" | grep -F -- "$IDENTITY_MATCH" || true)"
  [ -n "$IDENTITIES" ] || { echo "the provided .p12 holds no \"$IDENTITY_MATCH\" identity" >&2; exit 1; }
fi
[ "$(printf '%s\n' "$IDENTITIES" | wc -l)" -eq 1 ] \
  || { echo "the provided .p12 holds more than one identity; export exactly one:" >&2; printf '%s\n' "$IDENTITIES" >&2; exit 1; }

HASH="${IDENTITIES%% *}"
echo "signing with: ${IDENTITIES#* } ($HASH)"
CODESIGN_IDENTITY="$HASH" CODESIGN_KEYCHAIN="$KEYCHAIN" "$@"
