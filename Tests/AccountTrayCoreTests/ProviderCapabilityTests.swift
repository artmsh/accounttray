import Testing
@testable import AccountTrayCore

@Test func capabilityMatrixMatchesSpec() {
    #expect(ProviderCapability.of(.claude).supportsSwitch == true)
    #expect(ProviderCapability.of(.codex).supportsSwitch == true)
    #expect(ProviderCapability.of(.gemini).supportsSwitch == false)
    #expect(ProviderCapability.of(.deepseek).supportsOAuth == false)
    #expect(ProviderCapability.of(.deepseek).quotaModel == .balance)
    #expect(ProviderCapability.of(.gemini).quotaModel == .rollingBuckets)
}
