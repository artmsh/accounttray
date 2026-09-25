# Distribution: releases, snapshots, signing

How AccountTray reaches a machine: the two release channels and how they are versioned, the
snapshot auto-installer, and the signing and notarization setup behind both. The one-line installs
are in the [README](../README.md#install); the Nix flake is in [`NIX.md`](NIX.md).

## Installing

**Versioned release.** Grab the latest `.dmg` or `.zip` from
[Releases](https://github.com/artmsh/accounttray/releases), move `AccountTray.app` to `/Applications`, and
launch it — it lives in the menu bar (no Dock icon).

**Snapshot.** One rolling pre-release, rebuilt from `main` on every green push. Its download URLs
are stable, so they can be scripted or pinned in a nix flake:

```sh
curl -LO https://github.com/artmsh/accounttray/releases/download/snapshot/AccountTray-snapshot.dmg
# .zip and a snapshot.json sidecar (version, commit, sha256s) sit beside it
curl -s https://github.com/artmsh/accounttray/releases/download/snapshot/snapshot.json | jq .
```

The snapshot is marked pre-release, so `releases/latest` keeps pointing at the newest `v<N>`.
Settings shows a snapshot build as `AccountTray v5 · build 5.96 (snapshot 2ed4ef6)` — the same build
number the snapshot release is titled with — where a released one just shows `AccountTray v5`.
It is replaced in place on each push, so expect a download 404 for the few seconds of the
re-upload. A publish that fails mid-way leaves the channel empty or partly uploaded until the run is
re-run or the next green push to `main` replaces it; `snapshot.json` is uploaded last, so its
absence is the signal that the assets beside it are not a finished publish (see
[Snapshot channel](#snapshot-channel)).

**From source.** `./packaging/bundle.sh && open AccountTray.app`.

### Signing and Gatekeeper

Versioned releases are **ad-hoc signed** until Developer ID signing is set up. Snapshots are signed
with a stable **Apple Development** identity (since `0a2de70`; see
[Snapshot signing](#snapshot-signing-stable-identity-no-notarization)). Neither is notarized, so on
first launch right-click → Open (or allow it in System Settings → Privacy & Security). A stable
signature keeps Keychain "Always Allow" and launch-at-login across updates; ad-hoc builds re-prompt
for Keychain access after each update. Moving the credential pool to a vault ([`VAULT.md`](VAULT.md))
removes the prompts for AccountTray's own items without a signing identity. Nix installs skip the
Gatekeeper prompt altogether ([`NIX.md`](NIX.md#the-gatekeeper-upside)).

Local dev builds (`./packaging/bundle.sh`) stay ad-hoc signed by default — nothing in the signing
sections below is required to build and run AccountTray on your own machine.

## Versioning & releases

The project uses a **single integer version** (`VERSION` file, starting at `1`). Bump it in the
same change as any **non-minor code change**:

```sh
echo $(( $(cat VERSION) + 1 )) > VERSION
```

There are two release channels, and they never interfere:

**Versioned** (`v<VERSION>`, `.forgejo/workflows/ci.yml`). On a green push to `main`, CI cuts a
release **only when `v<VERSION>` isn't published yet** — so docs/CI-only commits (which leave
`VERSION` untouched) don't release. The release job builds the `.app`, packages `.zip` + `.dmg`,
compiles notes from the commit messages since the previous `v*` tag, and publishes through the
Forgejo releases API. Minor changes ride along into the next bump. `workflow_dispatch` on `main`
re-runs the same job by hand if a run failed after the bump landed.

**Snapshot** (`snapshot`, `.forgejo/workflows/snapshot.yml`). Every green push to `main` deletes and
re-creates one rolling pre-release on the fixed `snapshot` tag, pointing at the pushed commit, with
version-free asset names (`AccountTray-snapshot.zip`, `AccountTray-snapshot.dmg`, `snapshot.json`).
It is a pre-release, so `GET /releases/latest` still resolves to the newest `v<VERSION>`. Snapshot
builds keep `CFBundleShortVersionString = <VERSION>` and set `CFBundleVersion = <VERSION>.<commit
count>` plus a private `ATSnapshotCommit` key, so they stay valid to macOS while remaining
individually identifiable. Details in [Snapshot channel](#snapshot-channel).

The Nix flake pins `packages.default` to the newest `v<VERSION>` release (`nix/pin.json`); bumping
`VERSION` therefore means repinning it — see [`NIX.md`](NIX.md).

## Developer ID signing + notarization

CI releases (`.forgejo/workflows/ci.yml`, `release` job) sign with a Developer ID
Application certificate and notarize when the secrets below are present, and fall
back to the current ad-hoc build otherwise. This also makes `SMAppService`
launch-at-login reliable (`Sources/AccountTray/SettingsView.swift`) — it's
best-effort under ad-hoc signing today.

### One-time setup (manual — needs your Apple ID, 2FA)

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
- **Snapshot builds are signed with a stable identity, but never notarized.**
  With the `SNAPSHOT_SIGNING_*` secrets set (see
  [Snapshot signing](#snapshot-signing-stable-identity-no-notarization) below)
  every snapshot carries the same code identity, so Keychain "Always Allow" and
  launch-at-login survive an update; without them the build is ad-hoc and the
  run logs a warning. Notarization costs minutes of wall clock and is not worth
  paying on every push to `main` for a pre-release channel, so it stays
  release-only even once the Developer ID secrets exist. Same first-launch dance
  as today (right-click → Open).
- **Version stamping.** `CFBundleShortVersionString` stays the `VERSION` integer;
  `CFBundleVersion` becomes `<VERSION>.<commit count on main>` (e.g. `4.318`) via
  `BUILD_ID`, and the short sha lands in a private `ATSnapshotCommit` key via
  `SNAPSHOT_COMMIT`. Both env vars are read by `packaging/bundle.sh`, which
  rejects a `BUILD_ID` that is not period-separated integers — an invalid
  `CFBundleVersion` breaks the bundle. Settings then reads `AccountTray v4 · build 4.318
  (snapshot 2ed4ef6)`.
  Reproduce a snapshot build locally with:

  ```sh
  BUILD_ID="$(cat VERSION).$(git rev-list --count HEAD)" \
    SNAPSHOT_COMMIT="$(git rev-parse --short HEAD)" ./packaging/bundle.sh
  ```

- **Availability window, and there is no rollback.** Moving the tag means deleting
  the release, deleting the git tag, then re-creating both (Forgejo's releases API
  never deletes a tag, and creating a release over an existing tag silently leaves
  the ref on the old commit). The URLs above 404 from the release delete until the
  last upload — on the happy path, roughly the length of three uploads. Nothing is
  restored on failure: the job has no cleanup step, so where a run dies is what
  decides which of three states the channel is left in.
  - **Stale.** The release delete is the first destructive call; if it fails, the
    step exits before anything has been removed and the channel keeps serving the
    *previous* build. That is the protected-tag case below.
  - **Empty.** A failure at the tag delete, at the re-create, or on the *first*
    upload leaves the release with no assets at all: all three URLs 404.
  - **Partial.** The uploads run in a fixed order — `.zip`, `.dmg`, `snapshot.json`
    — and the step exits on the first non-2xx, so a failure on the second or third
    leaves the assets already uploaded **live, and serving the new build**, while
    the rest 404. That is why `snapshot.json` goes last: a missing or older sidecar
    beside a present `.zip` is the reliable signal that the run did not finish, and
    a consumer that resolves the channel through the sidecar should treat "no
    `snapshot.json`" as "do not trust this channel right now" rather than as an
    empty channel.

  Whichever it is, the fix is the same, and it works: re-run the workflow (Forgejo's
  per-run re-run replays the same `GITHUB_SHA`) or push again. The
  delete-then-re-create sequence is idempotent, and the upload loop deletes an
  existing asset of the same name before posting, so a partial state is overwritten
  rather than duplicated.
- **The auto-installer is one such consumer.** `packaging/accounttray-update.sh`
  (LaunchAgent `dev.corevector.accounttray.update`, installed by
  `packaging/accounttray-update-agent.sh`) reads `snapshot.json` first and fails
  closed on every state above: a 404 on the sidecar or the zip, or a zip whose
  sha256 disagrees with the sidecar (a republish that began between the two
  fetches), exits non-zero with the installed bundle untouched, and the next run
  ten minutes later picks up the finished publish. It identifies builds by
  `shortCommit` against the bundle's `ATSnapshotCommit`, never by `version`,
  because the commit count in `version` goes backwards on a force-push.
- **`snapshot` must stay out of every protected-tag rule**, or the delete steps
  return 422 and the channel stalls on the last published build.
- **Tokens.** The job prefers a `RELEASE_TOKEN` secret and falls back to the run
  token. `DELETE /repos/{owner}/{repo}/tags/{tag}` is a repo-write endpoint rather
  than a releases-unit one, so it is the one call that plausibly 403s under the
  fallback; the step says so in its failure message.

## Auto-install every snapshot

A LaunchAgent can keep `/Applications/AccountTray.app` on the snapshot channel, checking every
10 minutes (and at login):

```sh
packaging/accounttray-update-agent.sh install     # links ~/.local/bin/accounttray-update, loads the agent
packaging/accounttray-update-agent.sh status      # launchd state + last log lines
packaging/accounttray-update-agent.sh uninstall   # unloads the agent, removes the plist and the link
```

Run `install` from the checkout you keep: `~/.local/bin/accounttray-update` is a symlink into it.
Each run compares `snapshot.json`'s `shortCommit` with the installed bundle's `ATSnapshotCommit`
and exits without touching anything when they match. Otherwise it downloads the zip, checks its
sha256 against the sidecar, unpacks it with `ditto` next to the target, requires
`codesign --verify --deep --strict` (ad-hoc and stably-signed builds both pass) and the expected
bundle id and commit, then swaps the bundle in and strips quarantine. Any failure leaves the
installed app as it was and is retried on the next run. Everything is logged to
`~/Library/Application Support/AccountTray/update.log` (**not** `~/Library/Logs`: a disk
cleaner swept that directory on 2026-09-20 and took the log with it).

- **Relaunch.** If the replaced build was running, the updater stops exactly the pids whose
  executable is `/Applications/AccountTray.app/Contents/MacOS/AccountTray` and opens the new one.
  Dev builds and other copies are never signalled, and nothing is quit by name. If AccountTray was
  not running, the new build is installed and left stopped.
- **Channel switch.** A versioned release carries no `ATSnapshotCommit`, so with the agent loaded,
  an installed `v<N>` is replaced by the snapshot. Uninstall the agent to stay on releases.
- **Keychain prompts.** Snapshots are stably signed (the `SNAPSHOT_SIGNING_P12_*` secrets, see
  [Snapshot signing](#snapshot-signing-stable-identity-no-notarization)), so an auto-install keeps
  Keychain grants. Should those secrets ever go missing, the workflow falls back to an ad-hoc build
  — a new identity each build, so every auto-install would re-prompt for Keychain items AccountTray
  does not keep in the vault. A change of signing identity is logged as a `note:` line.
- **By hand.** `accounttray-update --dry-run` downloads, unpacks and verifies in a hidden
  staging dir inside the target directory (which proves it is writable), then removes it without
  swapping. `--target-dir DIR` installs somewhere other than `/Applications`, `--force` reinstalls
  the current commit, and `--no-relaunch` never stops or starts the app; a build left running that
  way keeps executing from a bundle that has been deleted, so restart it yourself.
  `accounttray-update --help` lists the rest. `packaging/test-accounttray-update.sh` runs its
  hermetic tests.
- **Reading `quit.log`.** An update restart is a SIGTERM, so it shows up in
  `~/Library/Application Support/AccountTray/quit.log` as `killed by SIGTERM` at the same second
  as a `restarted:` line in `update.log`. Both logs moved out of `~/Library/Logs/AccountTray`
  because a disk cleaner deletes that tree; an agent installed before the move keeps writing
  `update.stderr.log` to the old path until `packaging/accounttray-update-agent.sh install` is
  re-run, which re-renders the plist.

## Snapshot signing (stable identity, no notarization)

Ad-hoc signing (`codesign -s -`) gives every build a new code identity. Keychain
item ACLs — AccountTray's own pool, and the Claude CLI's `Claude Code-credentials`
item that a Claude switch writes — and `SMAppService` are matched against that
identity, so each update re-prompts once per item and "Always Allow" never sticks.
The fix needs a *stable* identity, not a paid one: the snapshot workflow signs with
the free-team **Apple Development** certificate.

Why that cert: its designated requirement is

```
identifier "dev.corevector.accounttray" and anchor apple generic and
certificate leaf[subject.CN] = "Apple Development: artm.ua@gmail.com (CD4BU2L2WX)" and
certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */
```

— it pins the certificate's **name**, not the certificate. Two builds of different
commits signed with it print byte-identical `codesign -d -r-` output (different
CDHashes, same DR, and each satisfies the other's DR), and a renewed Apple
Development cert (same CN) keeps it too. A self-signed cert also works but pins
`certificate leaf = H"<sha1>"`, so replacing it — e.g. on expiry — changes the code
identity and costs one more round of prompts.

The workflow wiring (`.forgejo/workflows/snapshot.yml`, *Build .app*):
`packaging/with-signing-keychain.sh` imports the `.p12` into a throwaway keychain,
puts it on the user search list for the length of the build, runs `bundle.sh`
with `CODESIGN_IDENTITY=<sha1>`, then restores the search list and deletes the
keychain — on failure too. The runner is a LaunchAgent running as the desktop
user, so nothing may outlive the step. Hardened runtime + secure timestamp are
unchanged (`bundle.sh` always passes `--options runtime --timestamp`).

One-time setup:

1. **Pick the cert.** `security find-identity -v -p codesigning` — the login
   keychain may hold more than one "Apple Development: artm.ua@gmail.com
   (CD4BU2L2WX)" (an old and a renewed one). Either gives the same DR; export the
   newest one whose key signs without a prompt:
   `CODESIGN_IDENTITY=<sha1> ./packaging/bundle.sh` succeeds with it.
2. **Export it as a `.p12`.** Keychain Access → login → *My Certificates* → expand
   the cert so its private key shows → select the cert → File → Export Items… →
   *Personal Information Exchange (.p12)* → `snapshot-signing.p12`, with a new
   password. Export exactly one identity: the helper fails a `.p12` holding two.
3. **Set the secrets** (never paste the file's bytes anywhere else):

   ```sh
   base64 -i snapshot-signing.p12 | tea actions secrets create --repo art/accounttray --stdin SNAPSHOT_SIGNING_P12_BASE64
   tea actions secrets create --repo art/accounttray --stdin SNAPSHOT_SIGNING_P12_PASSWORD   # type the password, then Ctrl-D
   ```

   or Forgejo → art/accounttray → Settings → Actions → Secrets, same names.
4. `rm -P snapshot-signing.p12`.
5. After the next green push to `main`, the *Build .app* log shows
   `signing with: Apple Development: …` and a `designated =>` line matching the
   one above, and the release notes say `signed: Apple Development: …`.

The **first** signed snapshot still prompts once per Keychain item: the existing
ACLs were written against ad-hoc identities. Click "Always Allow"; from then on
updates keep the grant. The snapshot secrets deliberately do not reuse
`DEVELOPER_ID_*` — see the header of `snapshot.yml`: a different cert kind means a
different DR, i.e. another round of prompts on every machine.

Reproduce locally without secrets (uses the login keychain; may show one
"codesign wants to access key" prompt):

```sh
CODESIGN_IDENTITY=<sha1 from find-identity> ./packaging/bundle.sh
codesign -d -r- AccountTray.app
```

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
`com.apple.quarantine` xattr, so a Nix install of either channel's un-notarized app launches
without the "unidentified developer" wall a browser download hits. Full details, including why the derivation
must prune AppleDouble files and set `dontFixup`, are in [`NIX.md`](NIX.md).
