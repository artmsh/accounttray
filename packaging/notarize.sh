#!/usr/bin/env bash
# Notarize an already Developer-ID-signed AccountTray.app, staple the ticket,
# and verify Gatekeeper accepts it.
#
# Requires AccountTray.app to already be signed with a "Developer ID
# Application" identity + hardened runtime (see bundle.sh's CODESIGN_IDENTITY).
#
# Auth (either one):
#   - Local dev: a notarytool keychain profile, default name "accounttray-notary".
#     Create once: xcrun notarytool store-credentials accounttray-notary \
#       --apple-id you@example.com --team-id TEAMID --password app-specific-pw
#     Override the profile name with NOTARY_PROFILE.
#   - CI: App Store Connect API key via NOTARY_KEY_ID, NOTARY_KEY_ISSUER,
#     NOTARY_KEY_PATH (path to the downloaded .p8).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="AccountTray.app"
[ -d "$APP" ] || { echo "error: $APP not found — run bundle.sh first" >&2; exit 1; }

codesign -dv "$APP" 2>&1 | grep -q "flags=.*runtime" || {
  echo "error: $APP is not hardened-runtime signed — notarization will be rejected" >&2
  exit 1
}

VER="$(cat VERSION 2>/dev/null || echo 1)"
ZIP="AccountTray-v${VER}-notarize.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ -n "${NOTARY_KEY_ID:-}" ]; then
  AUTH=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_KEY_ISSUER")
else
  AUTH=(--keychain-profile "${NOTARY_PROFILE:-accounttray-notary}")
fi

echo "submitting $ZIP for notarization..."
xcrun notarytool submit "$ZIP" "${AUTH[@]}" --wait --timeout 20m

echo "stapling ticket..."
xcrun stapler staple "$APP"

echo "verifying Gatekeeper acceptance..."
spctl -a -vvv -t install "$APP"
xcrun stapler validate "$APP"

rm -f "$ZIP"
echo "notarized $APP (v$VER)"
