import Testing
@testable import AccountTrayCore

@Test func displayVersionIsBareForAReleaseBuild() {
    #expect(AccountTrayCore.displayVersion(short: "4") == "4")
    #expect(AccountTrayCore.displayVersion(short: "4", snapshotCommit: nil) == "4")
}

@Test func displayVersionNamesTheCommitForASnapshotBuild() {
    #expect(AccountTrayCore.displayVersion(short: "4", snapshotCommit: "2ed4ef6")
            == "4 (snapshot 2ed4ef6)")
}

@Test func displayVersionFallsBackToDevWhenUnbundled() {
    #expect(AccountTrayCore.displayVersion(short: nil) == "dev")
    #expect(AccountTrayCore.displayVersion(short: nil, snapshotCommit: "2ed4ef6")
            == "dev (snapshot 2ed4ef6)")
}

/// Empty Info.plist values must read like a missing key, not like `" ()"`.
@Test func displayVersionTreatsBlankValuesAsAbsent() {
    #expect(AccountTrayCore.displayVersion(short: "  ", snapshotCommit: "  ") == "dev")
    #expect(AccountTrayCore.displayVersion(short: "4", snapshotCommit: "") == "4")
}
