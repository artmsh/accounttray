#!/usr/bin/env bash
# End-to-end check of packaging/with-signing-keychain.sh + bundle.sh, the path
# a build signs through with an identity from a .p12. Not part of `swift test`: it
# builds the release bundle (twice) and creates and deletes a temp keychain.
#
#   ./packaging/test-signing.sh
#
# Uses a throwaway self-signed code-signing identity minted here, so it needs no
# secrets and never touches a real private key. Asserts:
#   1. a stable identity gives a byte-identical designated requirement across two
#      builds with different CFBundleVersions (i.e. different CDHashes);
#   2. the user keychain search list is exactly as before, and no temp keychain
#      is left behind;
#   3. IDENTITY_MATCH rejects a .p12 holding the wrong kind of identity;
#   4. without secrets the helper falls back to ad-hoc and says so.
# Leaves no AccountTray.app behind (the repo root one is removed).
set -euo pipefail
cd "$(dirname "$0")/.."

T="$(mktemp -d "${TMPDIR:-/tmp}/at-test-signing.XXXXXX")"
trap 'rm -rf "$T" AccountTray.app' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 1 \
  -subj "/CN=AccountTray Test Signing" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "basicConstraints=critical,CA:false" 2>/dev/null
# -legacy: `security import` does not read OpenSSL 3's default PBES2 .p12.
openssl pkcs12 -export -legacy -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/test.p12" \
  -passout pass:test -name "AccountTray Test Signing"
rm -f "$T/k.pem"

security list-keychains -d user > "$T/search-before"
export P12_PASSWORD=test
P12_BASE64="$(base64 -i "$T/test.p12")"
export P12_BASE64

for n in 1 2; do
  BUILD_ID="1.$n" ./packaging/with-signing-keychain.sh ./packaging/bundle.sh > "$T/build$n.log" 2>&1 \
    || { cat "$T/build$n.log" >&2; fail "signed build $n"; }
  codesign -d -r- AccountTray.app 2>&1 | grep 'designated =>' > "$T/dr$n"
  grep -q 'certificate leaf = H"' "$T/dr$n" || fail "build $n is not signed with the test identity: $(cat "$T/dr$n")"
done
cmp -s "$T/dr1" "$T/dr2" || fail "designated requirement changed between builds: $(cat "$T/dr1") vs $(cat "$T/dr2")"
echo "ok: designated requirement stable across rebuilds"

security list-keychains -d user | cmp -s "$T/search-before" - || fail "user keychain search list changed"
if compgen -G "${TMPDIR:-/tmp}/at-signing.*" > /dev/null; then fail "temp keychain left behind"; fi
echo "ok: search list restored, no keychain left behind"

if IDENTITY_MATCH="Developer ID Application" ./packaging/with-signing-keychain.sh true > "$T/match.log" 2>&1; then
  fail "IDENTITY_MATCH accepted a self-signed identity"
fi
echo "ok: IDENTITY_MATCH rejects the wrong identity kind"

# shellcheck disable=SC2016  # expanded by the inner sh, on purpose
OUT="$(P12_BASE64='' ./packaging/with-signing-keychain.sh sh -c 'echo "identity=$CODESIGN_IDENTITY"')"
printf '%s\n' "$OUT" | grep -q '^::warning::' || fail "ad-hoc fallback did not warn"
printf '%s\n' "$OUT" | grep -q '^identity=-$' || fail "ad-hoc fallback did not set CODESIGN_IDENTITY=-"
echo "ok: loud ad-hoc fallback without secrets"
