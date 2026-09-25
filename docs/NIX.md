# Nix distribution

`flake.nix` at the repo root installs AccountTray on macOS through Nix.

## What it does — and what it does not

**It installs a prebuilt app. It does not build AccountTray from source.**

The derivation downloads the `AccountTray-<tag>.zip` that the `mac` Forgejo runner already built,
unpacks it, and drops `AccountTray.app` into `$out/Applications`. The binary inside is exactly the
one on the release page. Neither channel is Developer ID signed or notarized: versioned releases
(`packages.default`) are **ad-hoc signed**, and snapshots (`accounttray-snapshot`) carry a stable
**Apple Development** signature (see `docs/DISTRIBUTION.md`).

Building from source in a Nix derivation was evaluated and rejected, for reasons that are not going
to change soon:

| Blocker | Detail |
| --- | --- |
| Toolchain version | `Package.swift` is `// swift-tools-version: 6.0`. nixpkgs ships `swift`/`swiftpm` **5.10.1**, which refuses to parse a 6.0 manifest. |
| SDK / frontend mismatch | AppKit's and SwiftUI's `.swiftinterface` files are emitted by Apple's 6.x frontend. A 5.10.1 frontend cannot consume them, so `import SwiftUI` fails even after a tools-version downgrade. |
| Packaging tools | `packaging/bundle.sh` needs `codesign`, `/usr/libexec/PlistBuddy`, `ditto` and `hdiutil`. None are in nixpkgs; calling them at absolute system paths would be impure and would break the moment the Nix sandbox is enabled. |

The devShell is the honest half of that: it carries the auxiliary tooling (`curl`, `jq`,
`shellcheck`, `unzip`, `xcodegen`) and **deliberately contains no Swift**. `swift build`,
`swift test` and `./packaging/bundle.sh` run against the machine's own Xcode.

## Apple Silicon only

Every output — `packages`, `apps`, `checks`, `devShells`, `formatter` — exists for
**`aarch64-darwin` only**, for two independent reasons:

1. **The app is arm64-only.** `lipo -archs AccountTray.app/Contents/MacOS/AccountTray` on the v4
   release reports `arm64`, not `arm64 x86_64`. Rosetta translates x86_64 onto arm64, never the
   reverse, so these bits cannot run on an Intel Mac.
2. **nixpkgs has dropped Intel macOS.** Evaluating this flake's nixpkgs pin for that platform fails
   outright — so even the Swift-free devShell could not be evaluated there:

   ```sh
   nix eval --impure --expr \
     '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.x86_64-darwin.hello.name'
   # error: Nixpkgs 26.11 has dropped support for x86_64-darwin.
   ```

   `nix flake check --all-systems` does **not** show this and passes: `systems` lists only
   `aarch64-darwin`, so there are no x86_64-darwin outputs for it to evaluate. Adding
   `"x86_64-darwin"` to `systems` is what would turn the error above into a failing check.

If the release runner ever emits a universal binary, reason 2 still stands: an Intel entry would
need an older nixpkgs branch (`nixpkgs-26.05-darwin`), not just another string in `systems`.

## Licence

`meta.license` is **absent**, on purpose. The repository ships no `LICENSE` file, so there is no
licence to declare — and declaring one AccountTray does not have would be worse than declaring
nothing. (`null` is rejected by nixpkgs' meta check; `lib.licenses.unfree` would both invent terms
and make the package refuse to evaluate without `NIXPKGS_ALLOW_UNFREE`.) Add the real licence to
`meta` the day a `LICENSE` file lands.

## Usage

Flakes must be enabled. If they are not, prefix every command with
`--extra-experimental-features 'nix-command flakes'`.

```sh
# Install into your profile, then launch it the normal way
nix profile install git+https://github.com/artmsh/accounttray
open -a ~/.nix-profile/Applications/AccountTray.app

# Build without installing; ./result/Applications/AccountTray.app is the bundle
nix build git+https://github.com/artmsh/accounttray

# Launch straight out of the store, no install. This execs the bundle's binary
# directly rather than going through LaunchServices, so it will start a SECOND
# instance if one is already running, and the two will fight over the same
# Keychain items. Check `pgrep -fl AccountTray` first, and stop the extra one by
# pid (`kill <pid>`) — never by name, which would quit every instance.
nix run git+https://github.com/artmsh/accounttray

# Development shell (release/packaging tooling; Swift comes from your Xcode)
nix develop git+https://github.com/artmsh/accounttray
```

`$out/bin/accounttray` (what `nix run` and a profile install put on `$PATH`) is a wrapper that
`exec`s `Contents/MacOS/AccountTray` at its real path inside the bundle — **not** a symlink to it.
That is load-bearing, not tidiness: exec'ing the binary through a symlink leaves CFBundle resolving
`Bundle.main` to the symlink's own directory, so `bundleIdentifier` is `nil` and
`bundleURL.pathExtension` is `""`. AccountTray reads both — `SystemNotificationDelivery` treats that
as "unbundled" and silently drops every quota alert, and Settings reports the version as `dev`.
`checks.install` asserts the wrapper is not a symlink for exactly that reason.

The flake reference itself needs no special TLS setup: Nix's git fetcher accepts Forgejo's
certificate (verified — `nix flake metadata git+https://github.com/artmsh/accounttray` clones cleanly). Only
the release-asset download inside the builder trips over the private CA, and that is already handled
in the derivation; see the gotchas below.

As a flake input:

```nix
{
  inputs.accounttray.url = "git+https://github.com/artmsh/accounttray";

  # e.g. in a nix-darwin or home-manager module
  # environment.systemPackages = [ inputs.accounttray.packages.aarch64-darwin.default ];
}
```

### Make it visible to Spotlight and Launchpad

LaunchServices does not index `/nix/store`, so an installed AccountTray will **not** show up in
Spotlight or Launchpad on its own. Symlink it:

```sh
ln -sfn ~/.nix-profile/Applications/AccountTray.app ~/Applications/AccountTray.app
```

home-manager users can set `targets.darwin.linkApps` instead.

### The Gatekeeper upside

Files in `/nix/store` carry no `com.apple.quarantine` extended attribute, so the un-notarized app
launches from a Nix install **without** the "unidentified developer" wall that the same `.zip`
hits when a browser downloads it. That matters while Developer ID signing is shelved
(see `docs/DISTRIBUTION.md`).

To confirm the installed bundle's signature survived the trip:

```sh
nix run .#verify-install
```

That one is impure — it shells out to `/usr/bin/codesign` — which is why it is an app, not a
flake check.

## Channels: pinned release vs. rolling snapshot

| Attribute | Source | Pin file | Staleness |
| --- | --- | --- | --- |
| `packages.aarch64-darwin.default` (= `.accounttray`) | newest **versioned** release (`v<VERSION>`) | `nix/pin.json` | impossible — a v-tag's bytes never change |
| `packages.aarch64-darwin.accounttray-snapshot` | the rolling `snapshot` pre-release | `nix/snapshot.json` | refreshed by script, never by hand |

Why they are separate: a fixed-output derivation is identified *by* its hash. If the bytes behind a
rolling URL change and the pinned hash is stale, Nix does **not** refetch — the store path for that
hash already exists, so the build succeeds instantly and silently installs the **old** app.
Staleness is invisible. A stable URL is not enough; a rolling target needs machinery.

`nix/snapshot.json` ships with a placeholder hash and the snapshot release only exists once
`.forgejo/workflows/snapshot.yml` has run green on `main`. Until then
`nix build .#accounttray-snapshot` fails with a 404 from `fetchurl`, which is the intended
behaviour, not a bug.

### Refreshing the snapshot pin

```sh
nix run .#update-snapshot        # from the repo root
```

It reads the ~300-byte `snapshot.json` sidecar the workflow uploads next to the assets and rewrites
`nix/snapshot.json` from `.version`, `.commit` and `.assets.zip.{url,sha256}`. Because CI computes
that digest in the same job that produced the bytes, there is no trust-on-first-use window.
Commit the result.

### Refreshing the pinned release hash

When a new `v<VERSION>` lands, update `nix/pin.json`:

```sh
V=$(cat VERSION)
URL="https://github.com/artmsh/accounttray/releases/download/v$V/AccountTray-v$V.zip"
HASH=$(curl -fksSL "$URL" | shasum -a 256 | cut -d' ' -f1 \
        | xargs -I{} nix hash convert --hash-algo sha256 --to sri {})
jq -n --arg version "$V" --arg tag "v$V" --arg url "$URL" --arg hash "$HASH" \
   '{version: $version, tag: $tag, url: $url, hash: $hash}' > nix/pin.json
nix flake check      # `checks.install` re-fetches and re-validates the bundle
```

(`nix store prefetch-file` also works in principle but hits the TLS problem below inconsistently,
because `ssl-cert-file` is a restricted setting that a non-trusted user cannot override.)

## Gotchas baked into the derivation

Three things in `flake.nix` look optional and are not. Each was measured, and each fails in a way
that does not resemble its cause.

**1. `curlOptsList = [ "--insecure" ]` on the `fetchurl`.** Forgejo's certificate is issued by a
private root (`CN=Home Network CA`). That root is trusted in the macOS System keychain, so
`/usr/bin/curl` is happy — but it is **not** in `/etc/nix/macos-keychain.crt`, the bundle Nix hands
the builder. Without the flag the fetch dies with `curl failed to verify the legitimacy of the
server ... error: cannot download AccountTray-v4.zip from any mirror`.

Skipping verification is sound *here specifically*: this is a fixed-output derivation, so integrity
comes from `hash` — Nix discards anything whose digest does not match. TLS would only add
confidentiality against a MITM on your own LAN. If you would rather not, append the Home Network CA
PEM to a bundle and set `ssl-cert-file` in **`/etc/nix/nix.custom.conf`** (not `/etc/nix/nix.conf` —
Determinate overwrites that file), then
`sudo launchctl kickstart -k system/systems.determinate.nix-daemon`. Note that
`NIX_SSL_CERT_FILE` and `--option ssl-cert-file` are both ignored for a non-trusted user.

**2. The AppleDouble prune in `unpackPhase`.** The release workflow packs with
`ditto -c -k --keepParent`, which stores each file's xattrs and resource fork in an AppleDouble
sidecar. `ditto -x -k` folds them back in; `unzip` cannot, and materialises them as literal `._*`
files *inside* the bundle. Those files are not listed in `Contents/_CodeSignature/CodeResources`, so
the app fails verification and is killed at launch:

```
AccountTray.app: a sealed resource is missing or invalid
file added: .../Contents/Resources/._AppIcon.icns
```

`find . \( -name '._*' -o -name '__MACOSX' \) -prune -exec rm -rf {} +` after the unzip fixes it;
verified by hand on v4 (fails before, `valid on disk` after).

**3. `dontFixup = true`.** The darwin fixup phase runs `strip` and the auto-signing hook; either one
invalidates the code signature and the app is refused at launch as "damaged". `dontStrip` alone is
not enough — the signing hook still runs.

## What `nix flake check` covers

`nix flake check` evaluates every output and builds `checks.*`. It does **not** realize
`packages.*` — so on its own it would never notice a wrong hash, an unreachable Forgejo, the private-CA
problem, or a forgotten `dontFixup`. Two checks close that gap:

- **`checks.pins`** — offline; validates the shape of `nix/pin.json` and `nix/snapshot.json`, and
  rejects the placeholder hash in the *versioned* pin (the snapshot pin is allowed to hold it).
- **`checks.install`** — forces the fetch, the unzip and the prune to actually happen, then asserts
  the bundle is well formed, **carries no `._*` leftovers**, and that `bin/accounttray` is an exec
  wrapper rather than a symlink. Both negative assertions are the ones with teeth: `test -x` passes
  on the AppleDouble-polluted bundle too (stray files do not clear the executable bit), and it
  passes on a symlinked `bin/accounttray` too (which runs, but unbundled).

Neither check runs `codesign` — that would drag `/usr/bin` into a supposedly pure check. Use
`nix run .#verify-install` for that.

## Building from source: `accounttray-src` (opt-in, impure)

The table at the top still holds for a *pure* build. `packages.aarch64-darwin.accounttray-src`
gets around those blockers instead of solving them: it builds `AccountTray.app` from the flake's own
source tree with the **machine's Xcode** (`/usr/bin/swift`, the xcrun shim) and runs
`packaging/bundle.sh` unchanged, which calls `/usr/libexec/PlistBuddy` and `/usr/bin/codesign` at
their system paths. Nothing it compiles with is in the store, so the output is built from source
but **not reproducible**: it depends on whichever Xcode the building machine has selected. It is
never the default and never a flake check. The derivation lives in `nix/from-source.nix`.

```sh
nix build .#accounttray-src            # ./result/Applications/AccountTray.app
nix profile install .#accounttray-src
```

Requirements on the building machine:

- Xcode with a Swift 6 toolchain and an accepted licence (`xcrun swift --version`).
- The daemon's `sandbox` setting must be **`relaxed` or `false`**. The derivation sets
  `__noChroot = true`, which `relaxed` honours for this one derivation; under `sandbox = true` Nix
  refuses to build it. `--option sandbox relaxed` on the command line only works for a trusted
  user. Otherwise the daemon prints
  `ignoring the client-specified setting 'sandbox', because it is a restricted setting and you are not a trusted user`
  and uses its own value. Set it in `/etc/nix/nix.custom.conf` if you need to.
- aarch64-darwin only, like every other output. The nixpkgs pin cannot evaluate x86_64-darwin (see
  above).

Two things in the builder are not optional:

- **`swift build --disable-sandbox`** (passed through `SWIFT_BUILD_FLAGS`). SwiftPM wraps manifest
  compilation in its own `sandbox-exec`, and inside a Nix builder that fails with
  `sandbox-exec: sandbox_apply: Operation not permitted`. This was measured with the daemon on
  macOS's default, `sandbox = false`.
- **`/usr/bin` first on `PATH`.** A nixpkgs `codesign` (sigtool) must never shadow Apple's. It is
  a reimplementation, not the tool `bundle.sh` was written and tested against, so `bundle.sh` now
  calls `/usr/bin/codesign` by absolute path.

### Signing: ad-hoc, and what that costs

The build signs **ad-hoc**. There is no alternative: the builder cannot reach the login keychain
where the Apple Development identity lives, and the store is read-only once the build finishes.
The bundle carries no `ATSnapshotCommit`, so it presents as plain release `v<VERSION>`.

The cost is that an ad-hoc designated requirement is the binary's cdhash, which changes on **every
rebuild**. Keychain treats each rebuild as a new app, so the per-item "allow access" prompts that
the Apple Development-signed snapshots removed come back
(wiki: *Keychain prompts on ad-hoc builds*).

To get a stable identity, re-sign **a copy outside the store** with your local Apple Development
certificate. Nix cannot do this for you:

```sh
# The identity's SHA-1. A name such as "Apple Development" becomes ambiguous
# once a renewed certificate sits next to the old one, and codesign refuses it.
security find-identity -v -p codesigning

rm -rf ~/Applications/AccountTray.app
ditto ~/.nix-profile/Applications/AccountTray.app ~/Applications/AccountTray.app   # or ./result/...
chmod -R u+w ~/Applications/AccountTray.app   # store modes are r-x; codesign cannot rewrite them
codesign --force --deep --options runtime -s "<SHA-1 or 'Apple Development'>" \
  ~/Applications/AccountTray.app
codesign --verify --deep --strict ~/Applications/AccountTray.app
codesign -d -r- ~/Applications/AccountTray.app   # designated => … certificate leaf …, not a cdhash
```

Caveats:

- The `ditto` + `chmod` pair is required. Store files are mode `r-x`, and `ditto` keeps those modes.
  Without the `chmod`, `codesign --force` fails with `Permission denied`, and so does the next
  `rm -rf`. This was measured with an ad-hoc `-s -` re-sign of a real `accounttray-src` output.
- Use `~/Applications`, not `/Applications`. The snapshot auto-updater
  (`packaging/accounttray-update.sh`) owns `/Applications/AccountTray.app`. It replaces a bundle
  there that has no `ATSnapshotCommit` with the next snapshot, and that includes this build.
- The copy is outside Nix's control. `nix profile upgrade` does not touch it, so redo the copy and
  re-sign after every rebuild.
- Launch the re-signed copy, not the store one. Do **not** also create the Spotlight symlink from
  [Make it visible to Spotlight and Launchpad](#make-it-visible-to-spotlight-and-launchpad), because
  it would point `~/Applications/AccountTray.app` back at the ad-hoc store bundle.
- If both copies end up running, they compete for the same Keychain items. Check
  `pgrep -fl AccountTray` and stop the extra one by pid, never by name.
