# AccountTray built FROM THIS SOURCE TREE with the machine's own Xcode. This is
# the flake's default package, and it is IMPURE (#27).
#
# It sidesteps every blocker listed at the top of flake.nix rather than solving
# it: Swift 6 comes from /usr/bin/swift (the xcrun shim into Xcode), and
# packaging/bundle.sh runs unchanged, calling /usr/libexec/PlistBuddy and
# /usr/bin/codesign at their absolute system paths. None of that is in the
# store, so the result is built from source but NOT reproducible: it depends on
# whichever Xcode the builder machine has selected.
#
# Requirements on the building machine:
#   - Xcode (or the Command Line Tools) with a Swift 6 toolchain, license accepted.
#   - The daemon's `sandbox` must be `relaxed` or `false`. `__noChroot` is what
#     lets this one derivation out of the sandbox under `relaxed`; under
#     `sandbox = true` Nix refuses to build it at all. `--option sandbox relaxed`
#     on the command line is honoured only for trusted users.
#
# Signing: ad-hoc, always. The builder has no access to the login keychain (and
# the store is read-only afterwards), so there is no stable identity to sign
# with. Every rebuild therefore has a new code identity and re-triggers the
# Keychain prompts; docs/NIX.md has the re-sign-a-copy recipe.
{
  lib,
  stdenvNoCC,
  runtimeShell,
  src,
  version,
  platforms,
  homepage,
}:
stdenvNoCC.mkDerivation {
  pname = "accounttray-src";
  inherit version src;

  __noChroot = true;
  # Nothing to gain from a binary cache: another machine's output was built by
  # another Xcode, and nobody publishes this path anyway.
  preferLocalBuild = true;
  allowSubstitutes = false;

  buildPhase = ''
    runHook preBuild

    # The system toolchain must win over anything stdenv put on PATH — in
    # particular a nixpkgs `codesign` (sigtool), a reimplementation bundle.sh
    # was never tested against. bundle.sh already calls both system
    # tools by absolute path; this also makes `swift` the xcrun shim and gives
    # `#!/usr/bin/env bash` a bash.
    export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
    # Anything stdenv exported that would point swiftc/clang at a store SDK or
    # a different deployment target than Package.swift declares.
    unset SDKROOT DEVELOPER_DIR MACOSX_DEPLOYMENT_TARGET NIX_CFLAGS_COMPILE NIX_LDFLAGS
    # clang/swiftc module caches follow $HOME; the builder's is /homeless-shelter.
    # (SwiftPM itself resolves the passwd home, /var/empty, and just warns that
    # its user-level caches are disabled — harmless.)
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"

    # SwiftPM wraps manifest compilation in its own sandbox-exec, and nesting
    # that inside a Nix builder fails with "sandbox_apply: Operation not
    # permitted" (measured with the daemon on the macOS default, sandbox =
    # false). CODESIGN_IDENTITY left unset -> "-" (ad-hoc); SNAPSHOT_COMMIT
    # left unset -> the bundle presents as the plain VERSION release, not a
    # snapshot.
    SWIFT_BUILD_FLAGS="--disable-sandbox" bash packaging/bundle.sh

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Applications"
    cp -R AccountTray.app "$out/Applications/AccountTray.app"

    # An exec wrapper, not a symlink. Exec'ing the binary through a symlink
    # leaves CFBundle resolving Bundle.main to the symlink's own directory:
    # bundleIdentifier comes back nil, so SystemNotificationDelivery treats the
    # app as unbundled and drops every quota alert, and Settings reports the
    # version as "dev". The wrapper also survives the ~/.nix-profile/bin
    # indirection.
    mkdir -p "$out/bin"
    cat > "$out/bin/accounttray" <<EOF
    #!${runtimeShell}
    exec "$out/Applications/AccountTray.app/Contents/MacOS/AccountTray" "\$@"
    EOF
    chmod +x "$out/bin/accounttray"
    runHook postInstall
  '';

  # Strip and the darwin auto-signing hook would both invalidate the signature
  # bundle.sh just applied, and the app would then be refused at launch as
  # "damaged". dontStrip alone is not enough: the signing hook still runs.
  dontFixup = true;

  meta = {
    description =
      "AccountTray ${version} built from the flake's own source with the system Xcode "
      + "(impure: needs sandbox = relaxed or false; ad-hoc signed). See docs/NIX.md.";
    inherit homepage platforms;
    license = lib.licenses.asl20;
    mainProgram = "accounttray";
    sourceProvenance = [ lib.sourceTypes.fromSource ];
  };
}
