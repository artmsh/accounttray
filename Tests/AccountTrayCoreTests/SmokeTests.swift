import Testing
@testable import AccountTrayCore

@Test func coreVersionIsSet() {
    #expect(AccountTrayCore.version == "0.1.0")
}
