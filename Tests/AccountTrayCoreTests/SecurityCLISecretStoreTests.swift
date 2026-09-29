import Testing
import Foundation
@testable import AccountTrayCore

/// Records every `security` invocation instead of running it.
private final class FakeSecurity: @unchecked Sendable {
    var calls: [(args: [String], stdin: String?)] = []
    var reply: (Int32, Data) = (0, Data())
    var runner: SecurityCLISecretStore.Runner {
        { args, stdin in
            self.calls.append((args, stdin.map { String(decoding: $0, as: UTF8.self) }))
            return self.reply
        }
    }
}

@Test func readsThroughFindGenericPasswordAndStripsTheNewline() {
    let fake = FakeSecurity()
    fake.reply = (0, Data("go-keyring-base64:eyJ9\n".utf8))
    let store = SecurityCLISecretStore(run: fake.runner)
    #expect(store.get(service: "gemini", account: "antigravity") == Data("go-keyring-base64:eyJ9".utf8))
    #expect(fake.calls.first?.args == ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"])
    #expect(fake.calls.first?.stdin == nil)
}

@Test func missingItemReadsAsNil() {
    let fake = FakeSecurity()
    fake.reply = (44, Data())
    #expect(SecurityCLISecretStore(run: fake.runner).get(service: "s", account: "a") == nil)
}

@Test func binaryPayloadPrintedAsHexIsDecoded() {
    #expect(SecurityCLISecretStore.decodeHexIfBinary(Data("00ff7b".utf8)) == Data([0x00, 0xff, 0x7b]))
    // JSON and odd-length or mixed-case text are left alone.
    #expect(SecurityCLISecretStore.decodeHexIfBinary(Data(#"{"a":1}"#.utf8)) == Data(#"{"a":1}"#.utf8))
    #expect(SecurityCLISecretStore.decodeHexIfBinary(Data("abc".utf8)) == Data("abc".utf8))
}

@Test func writeGoesOverStdinAsHexNeverInArgv() throws {
    let fake = FakeSecurity()
    let secret = Data(#"{"claudeAiOauth":{"accessToken":"sk-secret"}}"#.utf8)
    try SecurityCLISecretStore(run: fake.runner).set(secret, service: "Claude Code-credentials", account: "art")
    let call = try #require(fake.calls.first)
    #expect(call.args == ["-i"])
    let hex = secret.map { String(format: "%02x", $0) }.joined()
    #expect(call.stdin == "add-generic-password -U -s \"Claude Code-credentials\" -a \"art\" -X \(hex)\n")
    #expect(!call.args.joined().contains("sk-secret"))
}

@Test func failedWriteThrows() {
    let fake = FakeSecurity()
    fake.reply = (51, Data())
    #expect(throws: KeychainError.status(51)) {
        try SecurityCLISecretStore(run: fake.runner).set(Data("x".utf8), service: "s", account: "a")
    }
}

@Test func quotingEscapesQuotesAndBackslashes() {
    #expect(SecurityCLISecretStore.quote(#"a "b" \c"#) == #""a \"b\" \\c""#)
}

/// End to end against the real `/usr/bin/security` and the login keychain, on a throwaway item:
/// a value written through `security -i` reads back byte-for-byte.
@Test func roundTripsThroughTheRealSecurityTool() throws {
    let store = SecurityCLISecretStore()
    let service = "dev.corevector.accounttray.test-\(ProcessInfo.processInfo.processIdentifier)"
    let value = Data(#"{"token":{"access_token":"x y \"z\""}}"#.utf8)
    defer { try? store.delete(service: service, account: "t") }
    try store.set(value, service: service, account: "t")
    #expect(store.get(service: service, account: "t") == value)
    try store.set(Data([0x00, 0x01, 0xfe]), service: service, account: "t")  // binary → hex path
    #expect(store.get(service: service, account: "t") == Data([0x00, 0x01, 0xfe]))
    try store.delete(service: service, account: "t")
    #expect(store.get(service: service, account: "t") == nil)
}
