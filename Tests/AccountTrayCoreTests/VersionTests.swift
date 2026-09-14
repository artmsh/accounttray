import Testing
@testable import AccountTrayCore

/// A versioned release stamps `CFBundleVersion = VERSION`, so the build says nothing the short
/// version has not already said and is left out.
@Test func displayVersionIsBareForAReleaseBuild() {
    #expect(AccountTrayCore.displayVersion(short: "5") == "v5")
    #expect(AccountTrayCore.displayVersion(short: "5", build: "5") == "v5")
    #expect(AccountTrayCore.displayVersion(short: "5", build: "5", snapshotCommit: nil) == "v5")
}

@Test func displayVersionNamesTheBuildAndCommitForASnapshotBuild() {
    #expect(AccountTrayCore.displayVersion(short: "5", build: "5.96", snapshotCommit: "2ed4ef6")
            == "v5 · build 5.96 (snapshot 2ed4ef6)")
}

/// A build that differs from the short version is shown even without a commit — it is still the
/// only thing that tells two bundles of the same VERSION apart.
@Test func displayVersionShowsADistinctBuildWithoutACommit() {
    #expect(AccountTrayCore.displayVersion(short: "5", build: "5.96") == "v5 · build 5.96")
}

/// Unbundled there is no version to prefix: "dev", never "vdev".
@Test func displayVersionFallsBackToDevWhenUnbundled() {
    #expect(AccountTrayCore.displayVersion(short: nil) == "dev")
    #expect(AccountTrayCore.displayVersion(short: nil, build: "5.96", snapshotCommit: "2ed4ef6")
            == "dev · build 5.96 (snapshot 2ed4ef6)")
}

/// Empty Info.plist values must read like a missing key, not like `" ()"` or `"build "`.
@Test func displayVersionTreatsBlankValuesAsAbsent() {
    #expect(AccountTrayCore.displayVersion(short: "  ", build: " ", snapshotCommit: "  ") == "dev")
    #expect(AccountTrayCore.displayVersion(short: "5", build: "", snapshotCommit: "") == "v5")
    #expect(AccountTrayCore.displayVersion(short: "5", build: " 5 ") == "v5")
}
