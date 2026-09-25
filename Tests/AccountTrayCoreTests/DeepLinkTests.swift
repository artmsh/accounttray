import Foundation
import Testing
@testable import AccountTrayCore

private func parse(_ s: String) throws -> DeepLink { try DeepLink.parse(URL(string: s)!) }

@Test func deepLinkParsesEveryRoute() throws {
    #expect(try parse("accounttray://popover") == .popover)
    #expect(try parse("accounttray://refresh") == .refresh)
    #expect(try parse("accounttray://settings") == .settings)
    #expect(try parse("accounttray://stats") == .stats(rescan: false))
    #expect(try parse("accounttray://add") == .add(provider: nil))
    #expect(try parse("accounttray://add?provider=codex") == .add(provider: .codex))
    #expect(try parse("accounttray://switch?provider=claude&email=a@b.co")
            == .switchAccount(provider: .claude, email: "a@b.co"))
}

@Test func deepLinkRescanFlag() throws {
    for on in ["1", "true", "YES"] {
        #expect(try parse("accounttray://stats?rescan=\(on)") == .stats(rescan: true))
    }
    for off in ["0", "false", "", "maybe"] {
        #expect(try parse("accounttray://stats?rescan=\(off)") == .stats(rescan: false))
    }
}

/// Hand-typed links: case, trailing slash, host-less form, raw provider values with a dash.
@Test func deepLinkIsLenientAboutSpelling() throws {
    #expect(try parse("AccountTray://Refresh") == .refresh)
    #expect(try parse("accounttray://settings/") == .settings)
    #expect(try parse("accounttray:popover") == .popover)
    #expect(try parse("accounttray:///stats?rescan=1") == .stats(rescan: true))
    #expect(try parse("accounttray://add?provider=Vercel-AI-Gateway") == .add(provider: .vercelAIGateway))
    // Percent-encoded `+` survives as part of the address.
    #expect(try parse("accounttray://switch?email=a%2Btag@b.co&provider=codex")
            == .switchAccount(provider: .codex, email: "a+tag@b.co"))
}

@Test func deepLinkRejectsUnknownRoutes() {
    #expect(throws: DeepLink.ParseError.unknownRoute("quit")) { try parse("accounttray://quit") }
    #expect(throws: DeepLink.ParseError.unknownRoute("stats/foo")) { try parse("accounttray://stats/foo") }
    #expect(throws: DeepLink.ParseError.unknownRoute("")) { try parse("accounttray://") }
}

@Test func deepLinkRejectsMalformedURLs() {
    #expect(throws: DeepLink.ParseError.wrongScheme("https")) { try parse("https://popover") }
    #expect(throws: DeepLink.ParseError.unknownProvider("chatgpt")) {
        try parse("accounttray://add?provider=chatgpt")
    }
    #expect(throws: DeepLink.ParseError.missingParameter("provider")) {
        try parse("accounttray://switch?email=a@b.co")
    }
    #expect(throws: DeepLink.ParseError.missingParameter("email")) {
        try parse("accounttray://switch?provider=claude")
    }
    #expect(throws: DeepLink.ParseError.missingParameter("email")) {
        try parse("accounttray://switch?provider=claude&email=")
    }
}

@Test func deepLinkAccountLookupMatchesProviderAndEmailCaseInsensitively() {
    let accounts = [Account(provider: .claude, email: "Me@x.io"),
                    Account(provider: .codex, email: "me@x.io")]
    #expect(DeepLink.account(provider: .codex, email: "ME@X.IO", in: accounts) == accounts[1])
    #expect(DeepLink.account(provider: .claude, email: "me@x.io", in: accounts) == accounts[0])
    #expect(DeepLink.account(provider: .gemini, email: "me@x.io", in: accounts) == nil)
}
