# Distribution: Developer ID signing + notarization

Local dev builds (`./packaging/bundle.sh`) stay ad-hoc signed by default — nothing
below is required to build and run AccountTray on your own machine.

CI releases (`.forgejo/workflows/ci.yml`, `release` job) sign with a Developer ID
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

3. **Base64-encode it for the Forgejo secret:**
   ```sh
   base64 -i developer-id.p12 | pbcopy
   ```

4. **App Store Connect API key for notarytool** (non-interactive; no per-key 2FA
   after creation). [appstoreconnect.apple.com/access/api](https://appstoreconnect.apple.com/access/api)
   → Keys → **+** → role *Developer* → download the `.p8` **once** (Apple won't
   let you re-download it). Note the Key ID and Issuer ID shown on that page.

5. **Set the Forgejo repo secrets** (Forgejo → art/accounttray → Settings → Actions →
   Secrets):
   | Secret | Value |
   |---|---|
   | `DEVELOPER_ID_P12_BASE64` | output of step 3 |
   | `DEVELOPER_ID_P12_PASSWORD` | password chosen in step 2 |
   | `NOTARY_KEY_ID` | Key ID from step 4 |
   | `NOTARY_KEY_ISSUER` | Issuer ID from step 4 |
   | `NOTARY_KEY_P8_BASE64` | `base64 -i AuthKey_XXXX.p8 \| pbcopy` |

6. Delete the local `developer-id.p12` and `.p8` once the secrets are set — they're
   only needed to seed Forgejo.

Once all five secrets exist, the next `main` push with a `VERSION` bump signs with
the Developer ID identity and notarizes automatically (`packaging/notarize.sh`).
Nothing else in the release job changes.

## Snapshot channel

`.forgejo/workflows/snapshot.yml` publishes one rolling pre-release on the fixed
`snapshot` tag, rebuilt from `main` on every green push. Stable download URLs —
they resolve by (tag, asset name) and survive every re-publish, so a nix flake or
an updater can hardcode them:

| Asset | URL |
|---|---|
| `AccountTray-snapshot.zip` | <https://github.com/artmsh/accounttray/releases/download/snapshot/AccountTray-snapshot.zip> |
| `AccountTray-snapshot.dmg` | <https://github.com/artmsh/accounttray/releases/download/snapshot/AccountTray-snapshot.dmg> |
| `snapshot.json` | <https://github.com/artmsh/accounttray/releases/download/snapshot/snapshot.json> |

Never hardcode `https://forge.example/attachments/<uuid>` or an `/api/v1/.../releases/<id>/...`
path: the attachment uuid and the release id are both minted fresh on every
re-publish.

`snapshot.json` is the machine-readable sidecar:

```json
{ "tag": "snapshot", "version": "4.318", "shortVersion": "4",
  "commit": "<full sha>", "shortCommit": "2ed4ef6", "builtAt": "…Z",
  "assets": { "zip": { "name": "…", "url": "…", "sha256": "…" }, "dmg": { … } } }
```

Notes on the channel:

- **It never becomes `latest`.** The release is created with `prerelease: true`,
  and Forgejo's `GET /releases/latest` filters on
  `is_draft=0 AND is_prerelease=0`, so it keeps resolving to the newest
  `v<VERSION>`. `draft: true` would have been wrong — a draft creates no git tag
  at all, so the download URLs would 404 for everyone.
- **Snapshot builds are ad-hoc signed even once the Developer ID secrets exist.**
  Notarization costs minutes of wall clock, and paying it on every push to `main`
  is not worth it for a pre-release channel. Same first-launch dance as today
  (right-click → Open).
- **Version stamping.** `CFBundleShortVersionString` stays the `VERSION` integer;
  `CFBundleVersion` becomes `<VERSION>.<commit count on main>` (e.g. `4.318`) via
  `BUILD_ID`, and the short sha lands in a private `ATSnapshotCommit` key via
  `SNAPSHOT_COMMIT`. Both env vars are read by `packaging/bundle.sh`, which
  rejects a `BUILD_ID` that is not period-separated integers — an invalid
  `CFBundleVersion` breaks the bundle. Settings then reads `AccountTray v4 (snapshot
  2ed4ef6)`.
  Reproduce a snapshot build locally with:

  ```sh
  BUILD_ID="$(cat VERSION).$(git rev-list --count HEAD)" \
    SNAPSHOT_COMMIT="$(git rev-parse --short HEAD)" ./packaging/bundle.sh
  ```

- **Availability window, and there is no rollback.** Moving the tag means deleting
  the release, deleting the git tag, then re-creating both (Forgejo's releases API
  never deletes a tag, and creating a release over an existing tag silently leaves
  the ref on the old commit). The URLs above 404 from the release delete until the
  last upload — on the happy path, roughly the length of two uploads. If the
  re-create or any upload fails *after* the deletes, the channel is left **empty**
  rather than stale: every URL above 404s until the next green push to `main`
  republishes it. Re-run the workflow, or push again, to restore it.
- **`snapshot` must stay out of every protected-tag rule**, or the delete steps
  return 422 and the channel stalls on the last published build.
- **Tokens.** The job prefers a `RELEASE_TOKEN` secret and falls back to the run
  token. `DELETE /repos/{owner}/{repo}/tags/{tag}` is a repo-write endpoint rather
  than a releases-unit one, so it is the one call that plausibly 403s under the
  fallback; the step says so in its failure message.

## Local ad-hoc → Developer ID (manual test)

```sh
security find-identity -v -p codesigning   # confirm "Developer ID Application: ..." is present
CODESIGN_IDENTITY="Developer ID Application: NAME (CD4BU2L2WX)" ./packaging/bundle.sh
xcrun notarytool store-credentials accounttray-notary \
  --apple-id you@example.com --team-id CD4BU2L2WX --password <app-specific-password>
./packaging/notarize.sh
```

## Nix channel

`flake.nix` publishes the *already built* release bundle to Nix users; it does not compile the app
(nixpkgs' Swift is 5.10.1, this package needs 6.x plus Apple's SDK). `packages.default` is pinned to
the newest `v<VERSION>` release via `nix/pin.json`, and `packages.accounttray-snapshot` tracks the
rolling `snapshot` pre-release via `nix/snapshot.json` (refreshed with `nix run .#update-snapshot`,
never by hand).

Worth knowing while Developer ID signing is shelved: `/nix/store` files carry no
`com.apple.quarantine` xattr, so a Nix install of the ad-hoc-signed app launches without the
"unidentified developer" wall a browser download hits. Full details, including why the derivation
must prune AppleDouble files and set `dontFixup`, are in [`NIX.md`](NIX.md).
