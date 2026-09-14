import XCTest
import AccountTrayCore
@testable import AccountTray

/// The add-account email field offers the addresses already used by other accounts. The list is a
/// pure function of the accounts, the selected provider and what has been typed, so it is tested
/// here rather than through the suggestion popup, which only exists on macOS 15 and lives in a
/// child window of the Settings panel.
@MainActor
final class EmailSuggestionsTests: XCTestCase {
    private func suggest(_ accounts: [Account], _ provider: ProviderID, _ typed: String = "") -> [String] {
        AddAccountPanel.emailSuggestions(existing: accounts, provider: provider, typed: typed)
    }

    func testOffersEveryDistinctEmailWhenNothingIsTyped() {
        let accounts = [
            Account(provider: .claude, email: "me@work.com"),
            Account(provider: .codex, email: "me@work.com"),
            Account(provider: .codex, email: "me@home.org"),
        ]
        XCTAssertEqual(suggest(accounts, .gemini), ["me@work.com", "me@home.org"])
    }

    /// Duplicates differing only in case are one address; the first spelling in the config wins.
    func testDeduplicatesCaseInsensitively() {
        let accounts = [
            Account(provider: .claude, email: "Me@Work.com"),
            Account(provider: .codex, email: "me@work.com"),
        ]
        XCTAssertEqual(suggest(accounts, .gemini), ["Me@Work.com"])
    }

    func testFiltersByCaseInsensitivePrefix() {
        let accounts = [
            Account(provider: .claude, email: "alice@work.com"),
            Account(provider: .codex, email: "bob@work.com"),
            Account(provider: .codex, email: "Albert@home.org"),
        ]
        XCTAssertEqual(suggest(accounts, .gemini, "AL"), ["alice@work.com", "Albert@home.org"])
        XCTAssertEqual(suggest(accounts, .gemini, "work"), [], "a prefix, not a substring")
    }

    /// `StatusModel.addAccount` upserts by pool key, so picking an address the selected provider
    /// already has would re-authenticate that account instead of adding one.
    func testHidesEmailsTheSelectedProviderAlreadyHas() {
        let accounts = [
            Account(provider: .claude, email: "me@work.com"),
            Account(provider: .codex, email: "ME@home.org"),
            Account(provider: .claude, email: "me@home.org"),
        ]
        XCTAssertEqual(suggest(accounts, .claude), [])
        XCTAssertEqual(suggest(accounts, .codex), ["me@work.com"])
        XCTAssertEqual(suggest(accounts, .gemini), ["me@work.com", "ME@home.org"])
    }

    /// An API-key account's "email" is a free-form label ("work"); only real addresses are offered,
    /// to API-key providers and browser sign-ins alike.
    func testOffersOnlyValuesThatLookLikeAddresses() {
        let accounts = [
            Account(provider: .openrouter, email: "work"),
            Account(provider: .anthropicAPI, email: "ops@corp.com"),
            Account(provider: .claude, email: "me@work.com"),
        ]
        XCTAssertEqual(suggest(accounts, .openaiAPI), ["ops@corp.com", "me@work.com"])
        XCTAssertEqual(suggest(accounts, .codex), ["ops@corp.com", "me@work.com"])
    }

    /// Once the field holds a suggestion verbatim there is nothing left to complete.
    func testDropsASuggestionThatIsAlreadyTypedInFull() {
        let accounts = [
            Account(provider: .claude, email: "me@work.com"),
            Account(provider: .claude, email: "me@work.com.au"),
        ]
        XCTAssertEqual(suggest(accounts, .codex, "ME@work.com"), ["me@work.com.au"])
    }

    /// Stray whitespace in a hand-edited config.json, or around what is typed, must not hide a match.
    func testIgnoresSurroundingWhitespace() {
        let accounts = [Account(provider: .claude, email: " me@work.com ")]
        XCTAssertEqual(suggest(accounts, .codex, " me@"), ["me@work.com"])
    }
}
