{
  # This flake builds AccountTray from this source tree with the machine's own
  # Xcode (.#default, also .#accounttray-src; the derivation is
  # nix/from-source.nix). The build is impure, and it is the only package:
  # nothing publishes prebuilt releases to download.
  #
  # Why not a pure build: AccountTray is a Swift 6 SwiftUI/AppKit app.
  # Package.swift declares `swift-tools-version: 6.0`, and it imports SwiftUI and
  # AppKit from the macOS SDK. nixpkgs ships swift/swiftpm 5.10.1, which cannot
  # parse a 6.0 manifest and cannot consume the `.swiftinterface` files Apple's
  # 6.x frontend emits for those frameworks. packaging/bundle.sh also needs
  # codesign and PlistBuddy, which are not in nixpkgs. So the derivation calls
  # the system toolchain at absolute paths and needs sandbox = relaxed or false.
  #
  # The devShell carries the auxiliary tooling only: `swift build`, `swift test`
  # and ./packaging/bundle.sh run against the machine's own Xcode, not Nix.
  description = "AccountTray — macOS menu-bar quota cockpit (built from source with the system Xcode; impure)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;

      # aarch64-darwin only, for two independent reasons:
      #
      #  1. The app. `swift build` on Apple Silicon emits an arm64-only binary
      #     (bundle.sh builds no universal binary), and Rosetta translates
      #     x86_64 onto arm64, never the reverse.
      #  2. nixpkgs. Evaluating this pin for x86_64-darwin throws "Nixpkgs 26.11
      #     has dropped support for x86_64-darwin", so even the Swift-free
      #     devShell cannot be evaluated there any more. Measured with
      #       nix eval --impure --expr \
      #         '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.x86_64-darwin.hello.name'
      #     `nix flake check --all-systems` does NOT surface it — with only
      #     aarch64-darwin in `systems` there is nothing there for it to
      #     evaluate; adding the system to the list is what makes it fail.
      #
      # An Intel entry would need an older nixpkgs branch
      # (nixpkgs-26.05-darwin), not just another string in this list.
      systems = [ "aarch64-darwin" ];

      forSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      homepage = "https://github.com/artmsh/accounttray";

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
        default = accounttray-src;

        # IMPURE: built from this tree with the system Xcode, ad-hoc signed. See
        # nix/from-source.nix. Not a flake check, because `nix flake check`
        # would then compile the app outside the sandbox.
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

        verify-install = mkVerifyInstall pkgs default;
      });

      apps = forSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/accounttray";
        };
        verify-install = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.verify-install}/bin/verify-install";
        };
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
            echo "accounttray devshell — packaging tooling only."
            echo "  swift build | swift test | ./packaging/bundle.sh  use the system Xcode ($(xcodebuild -version 2>/dev/null | head -1 || echo 'not found'))."
          '';
        };
      });

      formatter = forSystems (pkgs: pkgs.nixfmt-tree);
    };
}
