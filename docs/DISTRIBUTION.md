# Distribution: building, signing, installing

AccountTray is installed from source. Nothing publishes release archives, and the GitHub
repository has no releases. This page covers the source build, how a build is versioned, signing
and notarization by hand, and the local install hook that keeps `/Applications` on the committed
`main`. The Nix build is in [`NIX.md`](NIX.md).

## Build

```sh
./packaging/bundle.sh && open AccountTray.app
```

`bundle.sh` runs `swift build -c release`, assembles `AccountTray.app` in the repo root, stamps
the version into its `Info.plist` and signs it. The app lives in the menu bar and has no Dock icon.
It reads these environment variables:

| Variable | Effect |
|---|---|
| `CODESIGN_IDENTITY` | signing identity, by SHA-1 or name; default `-` (ad-hoc) |
| `CODESIGN_KEYCHAIN` | look the identity up in this keychain only (`with-signing-keychain.sh` sets it) |
| `BUILD_ID` | `CFBundleVersion`; default `VERSION`; must be period-separated integers |
| `SNAPSHOT_COMMIT` | short sha, stored as `ATSnapshotCommit` |
| `SWIFT_BUILD_FLAGS` | extra `swift build` flags (the Nix build passes `--disable-sandbox`) |

## Versioning

`VERSION` holds a single integer, and it is always `CFBundleShortVersionString`. Bump it in the
same change as any non-minor code change:

```sh
echo $(( $(cat VERSION) + 1 )) > VERSION
```

A build without `BUILD_ID` and `SNAPSHOT_COMMIT` is a release build: `CFBundleVersion` equals
`VERSION`, the bundle has no `ATSnapshotCommit`, and Settings shows `AccountTray v6`. A snapshot
build sets both:

```sh
BUILD_ID="$(cat VERSION).$(git rev-list --count HEAD)" \
  SNAPSHOT_COMMIT="$(git rev-parse --short HEAD)" ./packaging/bundle.sh
```

Settings then shows `AccountTray v6 · build 6.96 (snapshot 2ed4ef6)`. macOS requires
`CFBundleVersion` to be period-separated integers, so the commit count goes there and the sha goes
into `ATSnapshotCommit`. The count goes backwards after a force-push, so the updater identifies a
build by `ATSnapshotCommit`, never by `CFBundleVersion`. The install hook below makes snapshot
builds.

## Signing

An ad-hoc signature (`-`) gives every build a new code identity. Keychain item ACLs (AccountTray's
own pool, and the Claude CLI's `Claude Code-credentials` item that a switch writes) and
`SMAppService` launch-at-login are matched against that identity. After each rebuild the app
therefore asks once per Keychain item, and "Always Allow" does not stick. A vault
([`VAULT.md`](VAULT.md)) removes the prompts for AccountTray's own items. So does a stable identity,
which also keeps launch-at-login across rebuilds. The Claude CLI's item is read through
`/usr/bin/security` either way, because the CLI resets its ACL on every save:

```sh
security find-identity -v -p codesigning   # note the identity's SHA-1
CODESIGN_IDENTITY=<sha1> ./packaging/bundle.sh
codesign -d -r- AccountTray.app            # the designated requirement
```

Pass the SHA-1, not the name: a keychain can hold an old and a renewed certificate with the same
name, and `codesign` refuses an ambiguous name. A free-team Apple Development certificate is
enough. Its designated requirement pins the certificate's subject CN
(`Apple Development: you@example.com (TEAMID)`), not the certificate, so every build and a renewed
certificate with the same CN keep one code identity. A self-signed certificate also works, but its
requirement pins the certificate hash, so replacing it costs one more round of prompts. The first
stably signed build still asks once per item, because the existing ACLs name the ad-hoc identities.

`packaging/with-signing-keychain.sh <command>` imports an identity from a base64 `.p12`
(`P12_BASE64`, `P12_PASSWORD`) into a throwaway keychain, runs the command with
`CODESIGN_IDENTITY` set, and deletes the keychain afterwards, also on failure. Without both
variables it runs the command ad-hoc and prints a warning. `packaging/test-signing.sh` checks that
path end to end with a throwaway self-signed identity.

A build made on the machine carries no quarantine attribute, so Gatekeeper does not stop it. A
copy that was downloaded and is not notarized needs right-click → Open on first launch.

## Notarization by hand

Notarization needs a Developer ID Application certificate (Xcode → Settings → Accounts → Manage
Certificates → **+** → *Developer ID Application*) and a notarytool keychain profile:

```sh
CODESIGN_IDENTITY=<Developer ID SHA-1> ./packaging/bundle.sh
xcrun notarytool store-credentials accounttray-notary \
  --apple-id you@example.com --team-id TEAMID --password <app-specific-password>
./packaging/notarize.sh
```

`notarize.sh` submits the bundle, staples the ticket and checks it with `spctl`. `NOTARY_PROFILE`
names another profile; `NOTARY_KEY_ID`, `NOTARY_KEY_ISSUER` and `NOTARY_KEY_PATH` use an App Store
Connect API key instead. A Developer ID signature also makes `SMAppService` launch-at-login
reliable, which is best-effort under ad-hoc signing.

## Local install hook

`hooks/` keeps `/Applications/AccountTray.app` on the committed `main` of a checkout. Enable it
once per clone:

```sh
git config core.hooksPath hooks
```

First set `CODESIGN_IDENTITY` in `hooks/install.conf` to your own identity's SHA-1, or to `-` for
ad-hoc. The committed value is the maintainer's, and `codesign` fails with an identity that is not
in your keychain. The hook needs `jq`: macOS 15 and later ship `/usr/bin/jq`; on macOS 13 and 14
install one (`brew install jq`), which `install-post` finds on `PATH` and hands to the updater as
`ACCOUNTTRAY_UPDATE_JQ`.

A machine that ran the retired snapshot LaunchAgent (`dev.corevector.accounttray.update`) still
has it loaded, and it now exits 2 every ten minutes for want of a sidecar URL, or, from an older
checkout, downgrades the hook's install to the last published snapshot. Remove it before enabling
the hook:

```sh
launchctl bootout gui/$(id -u)/dev.corevector.accounttray.update
rm -f ~/Library/LaunchAgents/dev.corevector.accounttray.update.plist ~/.local/bin/accounttray-update
```

`reference-transaction` fires on every ref update. When `main` moved, it starts
`install-release` in the background, which builds the committed tree (not the working tree), and
only when the files in `INPUTS`, the toolchain version or the identity changed. The build is a
snapshot build. `install-post` then packs the bundle with `ditto`, writes a `snapshot.json`
sidecar with its sha256, and runs `packaging/accounttray-update.sh` with a `file://` URL to that
sidecar. Logs are in `~/.local/state/accounttray/` (`hook.log`, `build.log`, `post.log`, and
`FAILED` after a failed build); a failed build or install also posts a macOS notification.

## The updater

`packaging/accounttray-update.sh` installs the bundle that a `snapshot.json` sidecar names. It
needs `--manifest-url` (`https://` or `file://`) or `ACCOUNTTRAY_UPDATE_MANIFEST_URL`, and exits 2
without one. The sidecar:

```json
{ "shortCommit": "2ed4ef6", "version": "5.96",
  "assets": { "zip": { "url": "file:///…/app.zip", "sha256": "…" } } }
```

When `shortCommit` equals the installed bundle's `ATSnapshotCommit`, the run logs one
`ok: already current` line and exits. Otherwise it fetches the zip, checks its sha256, unpacks it
with `ditto` next to the target, requires `codesign --verify --deep --strict`, the bundle id and the
commit, swaps the bundle in with two renames and strips quarantine. Any failure leaves the installed
app as it was. A release build has no `ATSnapshotCommit`, so it counts as not current and is
replaced.

- **Relaunch.** If the replaced build was running, the updater stops exactly the pids whose
  executable is `<target>/Contents/MacOS/AccountTray` and opens the new bundle. Other copies are
  never signalled, and nothing is quit by name. If AccountTray was not running, it stays stopped.
- **Log.** Every run writes to `~/Library/Application Support/AccountTray/update.log`, not
  `~/Library/Logs`, because a disk cleaner swept that directory on 2026-09-20. After three failed
  runs in a row the menu-bar tooltip says `Updates failing since …` (`UpdateLogHealth`).
- **`quit.log`.** An update restart is a SIGTERM, so it appears in
  `~/Library/Application Support/AccountTray/quit.log` as `killed by SIGTERM` at the same second as
  a `restarted:` line in `update.log`.
- **By hand.** `--dry-run` downloads, unpacks and verifies, then removes the staging dir without
  swapping. `--target-dir DIR` installs somewhere other than `/Applications`, `--force` reinstalls
  the current commit, and `--no-relaunch` never stops or starts the app. `--help` lists the rest,
  and `packaging/test-accounttray-update.sh` runs the hermetic tests.
