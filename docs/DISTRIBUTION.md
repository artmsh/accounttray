# Distribution: Developer ID signing + notarization

Local dev builds (`./packaging/bundle.sh`) stay ad-hoc signed by default — nothing
below is required to build and run AccountTray on your own machine.

CI releases (`.github/workflows/ci.yml`, `release` job) sign with a Developer ID
Application certificate and notarize when the secrets below are present, and fall
back to the current ad-hoc build otherwise. This also makes `SMAppService`
launch-at-login reliable (`Sources/AccountTray/SettingsView.swift`) — it's
best-effort under ad-hoc signing today.

## One-time setup (manual — needs your Apple ID, 2FA)

1. **Developer ID Application certificate.** Xcode already has your account
   signed in (team `CD4BU2L2WX`). Xcode → Settings → Accounts → select the team →
   Manage Certificates → **+** → *Developer ID Application*. Xcode generates the
   CSR and installs the cert + key into your login keychain — no manual CSR/portal
   upload needed.

2. **Export it as a `.p12`.** Keychain Access → login keychain → *My Certificates*
   → find "Developer ID Application: ..." → right-click → Export → save as
   `developer-id.p12` with a password (this becomes `DEVELOPER_ID_P12_PASSWORD`).

3. **Base64-encode it for the GitHub secret:**
   ```sh
   base64 -i developer-id.p12 | pbcopy
   ```

4. **App Store Connect API key for notarytool** (non-interactive; no per-key 2FA
   after creation). [appstoreconnect.apple.com/access/api](https://appstoreconnect.apple.com/access/api)
   → Keys → **+** → role *Developer* → download the `.p8` **once** (Apple won't
   let you re-download it). Note the Key ID and Issuer ID shown on that page.

5. **Set the GitHub repo secrets** (`gh secret set NAME` or Settings → Secrets and
   variables → Actions):
   | Secret | Value |
   |---|---|
   | `DEVELOPER_ID_P12_BASE64` | output of step 3 |
   | `DEVELOPER_ID_P12_PASSWORD` | password chosen in step 2 |
   | `NOTARY_KEY_ID` | Key ID from step 4 |
   | `NOTARY_KEY_ISSUER` | Issuer ID from step 4 |
   | `NOTARY_KEY_P8_BASE64` | `base64 -i AuthKey_XXXX.p8 \| pbcopy` |

6. Delete the local `developer-id.p12` and `.p8` once the secrets are set — they're
   only needed to seed GitHub.

Once all five secrets exist, the next `main` push with a `VERSION` bump signs with
the Developer ID identity and notarizes automatically (`packaging/notarize.sh`).
Nothing else in the release job changes.

## Local ad-hoc → Developer ID (manual test)

```sh
security find-identity -v -p codesigning   # confirm "Developer ID Application: ..." is present
CODESIGN_IDENTITY="Developer ID Application: NAME (CD4BU2L2WX)" ./packaging/bundle.sh
xcrun notarytool store-credentials accounttray-notary \
  --apple-id you@example.com --team-id CD4BU2L2WX --password <app-specific-password>
./packaging/notarize.sh
```
