# Nix

`flake.nix` builds AccountTray from this source tree with the machine's own Xcode. There is no
prebuilt package, because nothing publishes release archives. The build is impure, and it works:
`nix build .#default` produced an ad-hoc signed `AccountTray.app` that passes
`codesign --verify --deep --strict` (measured on aarch64-darwin with `sandbox = false`,
2026-12-10).

## Outputs

| Output | What it is |
| --- | --- |
| `packages.aarch64-darwin.default` (= `.accounttray-src`) | `AccountTray.app` in `$out/Applications`, plus `$out/bin/accounttray` |
| `apps.aarch64-darwin.default` | runs that build |
| `apps.aarch64-darwin.verify-install` | `codesign --verify --deep --strict` on that build |
| `devShells.aarch64-darwin.default` | `curl`, `jq`, `shellcheck`, `unzip`, `xcodegen`; no Swift |

The flake has no `checks`: a check that builds the app would compile it outside the sandbox on every
`nix flake check`. `verify-install` is an app, not a check, because it calls `/usr/bin/codesign`.
The package declares `meta.license = lib.licenses.asl20`, matching `LICENSE`.

## Why the build is impure

A pure build is blocked:

| Blocker | Detail |
| --- | --- |
| Toolchain version | `Package.swift` is `// swift-tools-version: 6.0`. nixpkgs ships `swift`/`swiftpm` **5.10.1**, which refuses to parse a 6.0 manifest. |
| SDK / frontend mismatch | AppKit's and SwiftUI's `.swiftinterface` files are emitted by Apple's 6.x frontend. A 5.10.1 frontend cannot consume them, so `import SwiftUI` fails even after a tools-version downgrade. |
| Packaging tools | `packaging/bundle.sh` needs `codesign` and `/usr/libexec/PlistBuddy`, which are not in nixpkgs. |

`nix/from-source.nix` works around these instead of solving them. It builds with `/usr/bin/swift`
(the xcrun shim into Xcode) and runs `packaging/bundle.sh` unchanged, which calls PlistBuddy and
`/usr/bin/codesign` at their system paths. Nothing it compiles with is in the store, so the output
depends on whichever Xcode the building machine has selected.

## Requirements

- Xcode with a Swift 6 toolchain and an accepted licence (`xcrun swift --version`).
- The daemon's `sandbox` setting must be **`relaxed` or `false`**. The derivation sets
  `__noChroot = true`, which `relaxed` honours for this one derivation; under `sandbox = true` Nix
  refuses to build it. `--option sandbox relaxed` on the command line works only for a trusted
  user; otherwise the daemon ignores it and uses its own value. Set it in
  `/etc/nix/nix.custom.conf` if you need to.
- Apple Silicon. Every output exists for `aarch64-darwin` only: `swift build` there emits an
  arm64-only binary, and this flake's nixpkgs pin cannot evaluate `x86_64-darwin` at all
  (`Nixpkgs 26.11 has dropped support for x86_64-darwin`). An Intel entry would need an older
  nixpkgs branch, not just another string in `systems`.
- Flakes enabled, or `--extra-experimental-features 'nix-command flakes'` on every command.

## Usage

```sh
nix build .#default                      # ./result/Applications/AccountTray.app
nix profile install git+https://github.com/artmsh/accounttray
open -a ~/.nix-profile/Applications/AccountTray.app
nix run .#verify-install                 # check the built bundle's signature
nix develop                              # packaging tooling; Swift comes from your Xcode
```

`nix run .#default` also works, but it execs the binary directly rather than through
LaunchServices, so it starts a second instance if one is already running, and the two compete for
the same Keychain items. Check `pgrep -fl AccountTray` first and stop the extra one by pid, never by
name.

As a flake input:

```nix
{
  inputs.accounttray.url = "git+https://github.com/artmsh/accounttray";
  # environment.systemPackages = [ inputs.accounttray.packages.aarch64-darwin.default ];
}
```

LaunchServices does not index `/nix/store`, so a profile install does not show up in Spotlight or
Launchpad. Symlink it (`ln -sfn ~/.nix-profile/Applications/AccountTray.app ~/Applications/`) or
set home-manager's `targets.darwin.linkApps`.

## What the derivation must not drop

- **`swift build --disable-sandbox`**, passed through `SWIFT_BUILD_FLAGS`. SwiftPM wraps manifest
  compilation in its own `sandbox-exec`, and inside a Nix builder that fails with
  `sandbox-exec: sandbox_apply: Operation not permitted`, measured with the daemon on
  `sandbox = false`.
- **`/usr/bin` first on `PATH`.** A nixpkgs `codesign` (sigtool) must never shadow Apple's.
- **`dontFixup = true`.** The darwin fixup phase runs `strip` and the auto-signing hook; either one
  invalidates the signature, and the app is then refused at launch as "damaged".
- **An exec wrapper for `bin/accounttray`, not a symlink.** Exec'ing the binary through a symlink
  leaves CFBundle resolving `Bundle.main` to the symlink's directory: `bundleIdentifier` is `nil`,
  so `SystemNotificationDelivery` treats the app as unbundled and drops every quota alert, and
  Settings reports the version as `dev`.

## Signing: ad-hoc, and what that costs

The build signs **ad-hoc**: the builder cannot reach the login keychain, and the store is read-only
once the build finishes. The bundle carries no `ATSnapshotCommit`, so it presents as a release
build `v<VERSION>`. An ad-hoc designated requirement is the binary's cdhash, which changes on every
rebuild, so Keychain treats each rebuild as a new app and asks again for every item.

For a stable identity, re-sign a copy outside the store:

```sh
security find-identity -v -p codesigning     # use the SHA-1, not an ambiguous name

rm -rf ~/Applications/AccountTray.app
ditto ~/.nix-profile/Applications/AccountTray.app ~/Applications/AccountTray.app   # or ./result/...
chmod -R u+w ~/Applications/AccountTray.app   # store modes are r-x; codesign cannot rewrite them
codesign --force --deep --options runtime -s "<SHA-1>" ~/Applications/AccountTray.app
codesign --verify --deep --strict ~/Applications/AccountTray.app
codesign -d -r- ~/Applications/AccountTray.app   # designated => … certificate leaf …, not a cdhash
```

- Without the `chmod`, `codesign --force` fails with `Permission denied`, because `ditto` keeps
  the store's `r-x` modes.
- Use `~/Applications`, not `/Applications`. The local install hook
  ([`DISTRIBUTION.md`](DISTRIBUTION.md#local-install-hook)) owns `/Applications/AccountTray.app`,
  and its updater replaces a bundle there that has no `ATSnapshotCommit`.
- `nix profile upgrade` does not touch the copy, so redo the copy and the re-sign after every
  rebuild, and launch the copy, not the store bundle. Skip the Spotlight symlink above in that case,
  because it would point `~/Applications/AccountTray.app` back at the ad-hoc store bundle.
