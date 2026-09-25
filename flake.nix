{
  # This flake INSTALLS A PREBUILT APP. It does not build AccountTray from source.
  # (Exception, opt-in and impure: .#accounttray-src — see nix/from-source.nix.)
  #
  # AccountTray is a Swift 6 SwiftUI/AppKit app: Package.swift declares
  # `swift-tools-version: 6.0`, and it imports SwiftUI and AppKit from the macOS
  # SDK. nixpkgs ships swift/swiftpm 5.10.1, which cannot parse a 6.0 manifest
  # and cannot consume the `.swiftinterface` files Apple's 6.x frontend emits for
  # those frameworks. packaging/bundle.sh additionally needs codesign,
  # PlistBuddy, ditto and hdiutil, none of which are in nixpkgs. Building here
  # would mean reaching outside the store at absolute system paths — impure,
  # unreproducible, and broken the moment sandboxing is on.
  #
  # So the derivations below unpack the AccountTray.app that the
  # `mac` Forgejo runner already built and signed (releases ad-hoc, snapshots
  # Apple Development) and published, and the devShell carries
  # the *auxiliary* tooling only: `swift build`, `swift test` and
  # ./packaging/bundle.sh run against the machine's own Xcode, not against Nix.
  description = "AccountTray — macOS menu-bar quota cockpit (installs the prebuilt, un-notarized release or snapshot app; does not build from source)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;

      # aarch64-darwin only, for two independent reasons:
      #
      #  1. The app. Measured, not assumed:
      #       lipo -archs AccountTray.app/Contents/MacOS/AccountTray  ->  arm64
      #     on AccountTray-v4.zip. The release runner is Apple Silicon and does
      #     not emit a universal binary, and Rosetta translates x86_64 onto
      #     arm64, never the reverse — so an Intel Mac cannot run these bits.
      #  2. nixpkgs. Evaluating this pin for that platform throws "Nixpkgs 26.11
      #     has dropped support for x86_64-darwin", so even the Swift-free
      #     devShell cannot be evaluated there any more. Measured with
      #       nix eval --impure --expr \
      #         '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.x86_64-darwin.hello.name'
      #     `nix flake check --all-systems` does NOT surface it — with only
      #     aarch64-darwin in `systems` there is nothing there for it to
      #     evaluate; adding the system to the list is what makes it fail.
      #
      # If the runner ever starts producing `arm64 x86_64`, reason 2 still
      # stands: an Intel entry would need an older nixpkgs branch
      # (nixpkgs-26.05-darwin), not just another string in this list.
      systems = [ "aarch64-darwin" ];

      forSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      readPin = path: builtins.fromJSON (builtins.readFile path);
      versionedPin = readPin ./nix/pin.json;
      snapshotPin = readPin ./nix/snapshot.json;

      # The sentinel that nix/snapshot.json ships with until `nix run
      # .#update-snapshot` has written a real one.
      unpinnedHash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";

      homepage = "https://github.com/artmsh/accounttray";
      # The one place the canonical download base is written down. `checks.pins`
      # asserts both pins start with it, and `update-snapshot` refuses to write a
      # pin that does not.
      downloadPrefix = "https://github.com/artmsh/accounttray/releases/download/";
      snapshotMetaUrl = "${downloadPrefix}snapshot/snapshot.json";

      mkAccountTray =
        pkgs:
        {
          pname,
          pin,
          description,
        }:
        pkgs.stdenvNoCC.mkDerivation {
          inherit pname;
          version = pin.version;

          src = pkgs.fetchurl {
            inherit (pin) url hash;
            # Forgejo's leaf certificate is issued by a private root ("Home Network
            # CA"). That root is trusted in the macOS System keychain, so
            # /usr/bin/curl is happy, but it is NOT in the bundle Nix hands the
            # builder (/etc/nix/macos-keychain.crt), so the builder's curl aborts
            # with "curl failed to verify the legitimacy of the server".
            #
            # Skipping verification is sound *here* specifically: this is a
            # fixed-output derivation, so integrity is enforced by `hash` — Nix
            # discards anything whose digest does not match. TLS would only add
            # confidentiality against a MITM on the LAN. docs/NIX.md describes the
            # alternative (trust the CA in /etc/nix/nix.custom.conf) for anyone
            # who would rather not.
            curlOptsList = [ "--insecure" ];
          };

          nativeBuildInputs = [ pkgs.unzip ];

          # `ditto -c -k --keepParent` (what the release workflow packs with)
          # stores every file's xattrs and resource fork in an AppleDouble
          # sidecar. `ditto -x -k` folds those back in; `unzip` cannot, and
          # materialises them as literal `._*` files *inside* the bundle. Those
          # files are not in Contents/_CodeSignature/CodeResources, so the app
          # then fails `codesign --verify` ("a sealed resource is missing or
          # invalid") and is killed at launch. Verified by hand on v4: unzip
          # alone fails verification, unzip + this prune passes it.
          unpackPhase = ''
            runHook preUnpack
            unzip -q "$src"
            find . \( -name '._*' -o -name '__MACOSX' \) -prune -exec rm -rf {} +
            runHook postUnpack
          '';

          installPhase = ''
            runHook preInstall
            mkdir -p "$out/Applications"
            cp -R AccountTray.app "$out/Applications/AccountTray.app"

            # A wrapper, NOT `ln -s .../Contents/MacOS/AccountTray`. Exec'ing the
            # binary *through a symlink* leaves CFBundle resolving Bundle.main to
            # the symlink's own directory: bundleIdentifier comes back nil and
            # bundleURL.pathExtension is "" instead of "app". AccountTray reads
            # both — SystemNotificationDelivery.unbundled goes true and silently
            # swallows every quota alert, and Settings reports the version as
            # "dev". Measured with a probe bundle: symlink -> bundleID nil,
            # exec of the real path -> bundleID intact. The wrapper also survives
            # the extra ~/.nix-profile/bin indirection, which a symlink does not.
            mkdir -p "$out/bin"
            cat > "$out/bin/accounttray" <<EOF
            #!${pkgs.runtimeShell}
            exec "$out/Applications/AccountTray.app/Contents/MacOS/AccountTray" "\$@"
            EOF
            chmod +x "$out/bin/accounttray"
            runHook postInstall
          '';

          # Non-negotiable. The darwin fixup phase runs `strip` and the
          # auto-signing hook; either one invalidates the code signature the
          # release was packaged with, and the resulting launch failure
          # ("damaged", killed by taskgated) looks nothing like its cause.
          # `dontStrip` alone is not enough — the signing hook still runs.
          dontFixup = true;

          meta = {
            inherit description homepage;
            # `meta.license` is deliberately ABSENT: the repository ships no
            # LICENSE file, so there is no licence to assert. `null` is rejected
            # by check-meta ("expected a list but found null"), and
            # lib.licenses.unfree would both invent terms nobody wrote and make
            # the package refuse to evaluate without NIXPKGS_ALLOW_UNFREE. An
            # absent attribute is the accurate statement: unknown. Add the real
            # licence here the day a LICENSE file lands. See docs/NIX.md.
            platforms = systems;
            mainProgram = "accounttray";
            sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
          };
        };

      mkUpdateSnapshot =
        pkgs:
        pkgs.writeShellApplication {
          name = "update-snapshot";
          runtimeInputs = [
            pkgs.curl
            pkgs.jq
          ];
          text = ''
            # Rewrites nix/snapshot.json from the sidecar the snapshot workflow
            # publishes next to the assets. Cheap (~300 bytes) and honest: the
            # sha256 is computed by the same job that produced the bytes, so
            # there is no trust-on-first-use window the way there is with
            # `nix store prefetch-file`.
            set -euo pipefail

            case "''${1:-}" in
              -h|--help)
                echo "usage: update-snapshot [REPO_ROOT]"
                echo
                echo "Rewrites REPO_ROOT/nix/snapshot.json (default: \$PWD) from"
                echo "${snapshotMetaUrl}."
                exit 0
                ;;
              -*)
                echo "update-snapshot: unknown option '$1' (only [REPO_ROOT] is accepted)" >&2
                exit 2
                ;;
            esac

            root="''${1:-$PWD}"
            if [ ! -f "$root/nix/snapshot.json" ]; then
              echo "update-snapshot: run me from the repo root, or pass it as \$1" >&2
              echo "  (no $root/nix/snapshot.json)" >&2
              exit 1
            fi

            # -k for the same private-CA reason as the fetchurl above; the digest
            # we are being handed is what actually protects us, and Nix re-checks
            # it against the downloaded bytes.
            if ! meta=$(curl -fksSL ${lib.escapeShellArg snapshotMetaUrl}); then
              echo "" >&2
              echo "update-snapshot: could not read ${snapshotMetaUrl}" >&2
              echo "  A 404 means no snapshot release has been published yet — it appears the" >&2
              echo "  first time .forgejo/workflows/snapshot.yml runs green on main." >&2
              echo "  Anything else: Forgejo is unreachable from here." >&2
              exit 1
            fi

            version=$(jq -er '.version' <<<"$meta")
            commit=$(jq -er '.commit' <<<"$meta")
            url=$(jq -er '.assets.zip.url' <<<"$meta")
            sha=$(jq -er '.assets.zip.sha256' <<<"$meta")

            # The sidecar is written by the release runner, and a runner whose
            # GITHUB_SERVER_URL is the instance's internal ROOT_URL will happily
            # publish a URL only its own LAN can resolve. `checks.pins` would
            # reject that later with a bare "malformed pin"; catching it here says
            # what actually went wrong and which side needs the fix.
            case "$url" in
              ${lib.escapeShellArg downloadPrefix}*) ;;
              *)
                echo "update-snapshot: refusing to pin a non-canonical asset URL" >&2
                echo "  got:      $url" >&2
                echo "  expected: ${downloadPrefix}..." >&2
                echo "  The snapshot workflow published the wrong host. Fix PUBLIC in" >&2
                echo "  .forgejo/workflows/snapshot.yml and let it republish." >&2
                exit 1
                ;;
            esac
            hash=$(nix hash convert --hash-algo sha256 --to sri "$sha")

            jq -n \
              --arg version "$version" \
              --arg tag snapshot \
              --arg url "$url" \
              --arg hash "$hash" \
              --arg commit "$commit" \
              '{version: $version, tag: $tag, url: $url, hash: $hash, commit: $commit}' \
              > "$root/nix/snapshot.json"

            echo "pinned snapshot $version ($commit)"
            cat "$root/nix/snapshot.json"
          '';
        };

      # Impure on purpose, and therefore NOT a flake check: it shells out to
      # /usr/bin/codesign, which lives outside the store.
      mkVerifyInstall =
        pkgs: app:
        pkgs.writeShellApplication {
          name = "verify-install";
          text = ''
            set -euo pipefail
            app=${app}/Applications/AccountTray.app
            echo "verifying $app"
            /usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
            echo "signature OK (ad-hoc — this app is not Developer ID signed)"
          '';
        };
    in
    {
      packages = forSystems (pkgs: rec {
        default = accounttray;

        # Pinned to the newest *versioned* release. A v-tag's bytes never change,
        # so this pin is genuinely immutable and cannot go silently stale.
        accounttray = mkAccountTray pkgs {
          pname = "accounttray";
          pin = versionedPin;
          description =
            "AccountTray ${versionedPin.version} — macOS menu-bar quota cockpit. "
            + "Installs the prebuilt, ad-hoc-signed AccountTray.app from the ${versionedPin.tag} "
            + "release on Forgejo; it is not built from source (see the comment at the top of flake.nix).";
        };

        # The rolling pre-release, republished on every green push to main. Its
        # URL is stable but its bytes are not, which is the worst case for a
        # fixed-output derivation: a stale hash does not error, it resolves to a
        # store path that already exists and installs the OLD app. Hence a
        # separate attribute with a machine-written pin — never hand-edit
        # nix/snapshot.json.
        accounttray-snapshot = mkAccountTray pkgs {
          pname = "accounttray-snapshot";
          pin = snapshotPin;
          description =
            "AccountTray rolling snapshot (${snapshotPin.version}) — prebuilt, Apple Development-signed app "
            + "from the `snapshot` pre-release on Forgejo. Run `nix run .#update-snapshot` first: "
            + "nix/snapshot.json ships with a placeholder hash, and the snapshot release only "
            + "exists once .forgejo/workflows/snapshot.yml has run on main.";
        };

        # Opt-in and IMPURE: built from this tree with the system Xcode, ad-hoc
        # signed. Never the default and never a check. See nix/from-source.nix.
        # aarch64-darwin only like everything else here: the nixpkgs pin cannot
        # evaluate x86_64-darwin at all (see `systems`).
        accounttray-src = pkgs.callPackage ./nix/from-source.nix {
          inherit homepage;
          platforms = systems;
          version = lib.fileContents ./VERSION;
          # Only what SwiftPM and bundle.sh read. Tests/ is required: SwiftPM
          # validates every declared target's directory even for `swift build`.
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./Package.swift
              ./Sources
              ./Tests
              ./packaging
              ./VERSION
            ];
          };
        };

        update-snapshot = mkUpdateSnapshot pkgs;
        verify-install = mkVerifyInstall pkgs default;
      });

      apps = forSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/accounttray";
        };
        update-snapshot = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.update-snapshot}/bin/update-snapshot";
        };
        verify-install = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.verify-install}/bin/verify-install";
        };
      });

      checks = forSystems (pkgs: {
        # Offline, cheap, and asymmetric on purpose: the versioned pin must carry
        # a real hash, the snapshot pin is allowed to still hold the placeholder.
        pins = pkgs.runCommand "accounttray-check-pins" { nativeBuildInputs = [ pkgs.jq ]; } ''
          check() {
            jq -e '
              (.version | type == "string" and length > 0) and
              (.tag     | type == "string" and length > 0) and
              (.url     | startswith("${downloadPrefix}")) and
              (.hash    | startswith("sha256-"))
            ' "$1" > /dev/null || { echo "$1: malformed pin" >&2; exit 1; }
          }
          check ${./nix/pin.json}
          check ${./nix/snapshot.json}

          if [ "$(jq -r .hash ${./nix/pin.json})" = ${lib.escapeShellArg unpinnedHash} ]; then
            echo "nix/pin.json still holds the placeholder hash — a versioned pin must be real" >&2
            exit 1
          fi
          touch $out
        '';

        # This one forces the fetch, the unzip and the AppleDouble prune to
        # actually happen — `nix flake check` never realizes packages.*, so
        # without it a wrong hash, an unreachable Forgejo, the private-CA problem
        # and a forgotten dontFixup would all pass unnoticed.
        #
        # Note what it asserts: `test -x` alone would have passed on the *broken*
        # bundle too, because the stray AppleDouble files do not clear the
        # executable bit. The `._*` assertion is the one with teeth.
        install =
          pkgs.runCommand "accounttray-check-install"
            {
              # NOT `pkg`: stdenv's setup.sh uses a global shell variable of that
              # name while it walks the build inputs, so a derivation attribute
              # called `pkg` is silently overwritten before buildCommand runs
              # (it arrives holding a random setup-hook store path, and every
              # assertion below then fails against a directory that does not
              # exist).
              accounttrayPkg = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}";
            }
            ''
              app="$accounttrayPkg/Applications/AccountTray.app"
              test -x "$app/Contents/MacOS/AccountTray"
              test -f "$app/Contents/Info.plist"
              test -f "$app/Contents/_CodeSignature/CodeResources"
              if find "$app" -name '._*' -o -name '__MACOSX' | grep -q .; then
                echo "AppleDouble leftovers in the bundle — codesign --verify will reject it" >&2
                exit 1
              fi

              # $out/bin/accounttray must exec the binary at its real path inside
              # the bundle. A symlink passes `test -x` and even runs — but
              # Bundle.main then resolves to $out/bin, and the app drops every
              # notification. `test ! -L` is the assertion with teeth.
              test -x "$accounttrayPkg/bin/accounttray"
              test ! -L "$accounttrayPkg/bin/accounttray"
              grep -q 'Applications/AccountTray.app/Contents/MacOS/AccountTray' "$accounttrayPkg/bin/accounttray"
              touch $out
            '';
      });

      devShells = forSystems (pkgs: {
        # Deliberately contains no swift. See the top of this file: the toolchain
        # for this project is the machine's Xcode, and pretending otherwise would
        # hand you a 5.10.1 compiler that cannot even parse Package.swift.
        default = pkgs.mkShellNoCC {
          name = "accounttray";
          packages = [
            pkgs.curl
            pkgs.jq
            pkgs.shellcheck
            pkgs.unzip
            pkgs.xcodegen
          ];
          shellHook = ''
            echo "accounttray devshell — release/packaging tooling only."
            echo "  swift build | swift test | ./packaging/bundle.sh  use the system Xcode ($(xcodebuild -version 2>/dev/null | head -1 || echo 'not found'))."
            echo "  nix run .#update-snapshot   repin nix/snapshot.json from the published sidecar"
          '';
        };
      });

      formatter = forSystems (pkgs: pkgs.nixfmt-tree);
    };
}
