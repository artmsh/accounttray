import Foundation
import Testing
@testable import AccountTrayCore

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }

    mutating func bytes(count: Int) -> Data {
        Data((0..<count).map { _ in UInt8(truncatingIfNeeded: next()) })
    }
}

@Suite struct PropertyTests {
    private static func check(_ generate: (inout SplitMix64, Int) throws -> Void) {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["TEST_SEED"].flatMap(UInt64.init) ?? 4_706_898_589_991_917_904
        let iterations = max(1, environment["TEST_ITERS"].flatMap(Int.init) ?? 64)
        let reproduction = "TEST_SEED=\(seed) TEST_ITERS=\(iterations)"
        // A parser trap terminates the process before Testing can report an issue.
        FileHandle.standardError.write(Data("Property inputs: \(reproduction)\n".utf8))
        var random = SplitMix64(state: seed)
        for iteration in 0..<iterations {
            do { try generate(&random, iteration) }
            catch {
                Issue.record("Case \(iteration) failed: \(error). Reproduce with \(reproduction)")
                return
            }
        }
    }

    private struct Capture: Sendable {
        let name: String
        let data: Data
        let agrees: @Sendable (Data) throws -> Bool
        let read: @Sendable (Data) throws -> Void

        init<Value: Equatable>(
            _ name: String, _ json: String, parse: @escaping @Sendable (Data) throws -> Value
        ) {
            let original = Data(json.utf8)
            self.name = name
            data = original
            agrees = { try parse($0) == parse(original) }
            read = { _ = try parse($0) }
        }
    }

    private struct Money: Equatable {
        let amount: Decimal
        let currency: String

        init(_ value: (amount: Decimal, currency: String)) {
            amount = value.amount
            currency = value.currency
        }
    }

    private static let captures: [Capture] = [
        .init("Claude usage", Fixtures.claudeUsageMax) { data in
            let result = try ClaudeUsageParser.parse(data)
            return UsageReport(windows: result.windows, extra: result.extra)
        },
        .init("Claude profile", Fixtures.claudeProfile, parse: ClaudeProfileParser.parse),
        .init("Codex log", Fixtures.codexRateLimitsCurrent, parse: CodexRateLimitParser.snapshot(fromLog:)),
        .init("Codex usage", Fixtures.codexUsageWithResetCredits, parse: CodexRateLimitParser.snapshot(fromUsage:)),
        .init("Codex reset credits", Fixtures.codexResetCreditsDetails, parse: CodexRateLimitParser.resetCreditDetails),
        .init("Gemini load", Fixtures.geminiLoad, parse: GeminiQuotaParser.parseLoad),
        .init("Gemini quota", Fixtures.geminiQuota, parse: GeminiQuotaParser.parseQuota),
        .init("Antigravity quota summary", Fixtures.antigravityQuotaSummary, parse: GeminiQuotaParser.parseQuotaSummary),
        .init("Gemini service usage", Fixtures.geminiServiceUsage) {
            GeminiServiceUsageParser.parseMetrics(GeminiServiceUsageParser.parseMetrics($0))
        },
        .init("DeepSeek balance", Fixtures.deepseekBalance, parse: DeepSeekBalanceParser.parse),
        .init("Anthropic costs", Fixtures.anthropicCostReportPage1) {
            Money(try AnthropicCostReportParser.totalSpend($0))
        },
        .init("Anthropic cursor", Fixtures.anthropicCostReportPage1, parse: AnthropicCostReportParser.nextPage),
        .init("OpenAI costs", Fixtures.openaiCostsPage1) { Money(try OpenAICostParser.totalSpend($0)) },
        .init("OpenAI cursor", Fixtures.openaiCostsPage1, parse: OpenAICostParser.nextPage),
        .init("OpenAI spend limit", Fixtures.openaiSpendLimit, parse: OpenAICostParser.spendLimit),
        .init("OpenRouter key", Fixtures.openrouterKey, parse: OpenRouterKeyParser.parseKey),
        .init("OpenRouter credits", Fixtures.openrouterCredits, parse: OpenRouterKeyParser.parseCredits),
        .init("Vercel credits", Fixtures.vercelCredits) { data in
            let result = try VercelCreditsParser.parse(data)
            return [result.balance.total, result.totalUsed]
        }
    ]

    // Splice at object openings outside strings, preserving numeric lexemes and existing fields.
    private static func addingUnknownFields(to original: Data, random: inout SplitMix64) -> Data {
        var result = Data()
        var inString = false
        var escaped = false
        for index in original.indices {
            let byte = original[index]
            result.append(byte)
            if escaped { escaped = false }
            else if inString && byte == 0x5C { escaped = true }
            else if byte == 0x22 { inString.toggle() }
            else if !inString && byte == 0x7B {
                result.append(contentsOf: #""_future_\#(random.next())":[null,true,{"text":"{ \" }"}]"#.utf8)
                let rest = original[original.index(after: index)...]
                if rest.first(where: { ![9, 10, 13, 32].contains($0) }) != 0x7D { result.append(0x2C) }
            }
        }
        return result
    }

    private struct Failure: Error, CustomStringConvertible { let description: String }

    @Test func providerParsersIgnoreUnknownFields() {
        Self.check { random, _ in
            for capture in Self.captures {
                let mutated = Self.addingUnknownFields(to: capture.data, random: &random)
                guard try capture.agrees(mutated) else {
                    throw Failure(description: "\(capture.name) changed after adding unknown fields")
                }
            }
        }
    }

    @Test func providerParsersSurviveDamagedCaptures() {
        Self.check { random, _ in
            for capture in Self.captures {
                var corrupted = capture.data
                let offset = Int.random(in: corrupted.indices, using: &random)
                switch random.next() % 3 {
                case 0: corrupted.removeSubrange(offset...)
                case 1: corrupted[offset] = UInt8.random(in: .min ... .max, using: &random)
                default: corrupted.replaceSubrange(offset...offset, with: #"null"#.utf8)
                }
                // Some parsers return partial data, while others reject malformed input.
                try? capture.read(corrupted)
            }
        }
    }

    // Fixture-side printer for the documented URL protocol, which has no app-side printer.
    private static func url(for link: DeepLink) throws -> URL {
        var components = URLComponents()
        components.scheme = "accounttray"
        switch link {
        case .popover: components.host = "popover"
        case .refresh: components.host = "refresh"
        case .settings: components.host = "settings"
        case .stats(let rescan):
            components.host = "stats"
            if rescan { components.queryItems = [.init(name: "rescan", value: "1")] }
        case .add(let provider):
            components.host = "add"
            if let provider { components.queryItems = [.init(name: "provider", value: provider.rawValue)] }
        case .switchAccount(let provider, let email):
            components.host = "switch"
            components.queryItems = [.init(name: "provider", value: provider.rawValue),
                                     .init(name: "email", value: email)]
        }
        return try #require(components.url)
    }

    @Test func deepLinkParsePrintRoundTrip() {
        Self.check { random, _ in
            let providers = ProviderID.allCases
            let label = ["dev+", "a&b=", "café", "#tag", "a%2Bb", "two words"].randomElement(using: &random)!
            let email = "\(label)\(random.next())@example.test"
            let links: [DeepLink] = [.popover, .refresh, .settings, .stats(rescan: true), .stats(rescan: false),
                                     .add(provider: nil)]
                + providers.flatMap { [.add(provider: $0), .switchAccount(provider: $0, email: email)] }
            for link in links {
                try #require(DeepLink.parse(Self.url(for: link)) == link)
            }
        }
    }

    @Test func alertEvaluatorHoldsStateInsideHysteresisBands() {
        Self.check { random, _ in
            let evaluator = AlertEvaluator()
            let low = Double.random(in: 10.01...69.99, using: &random)
            let high = Double.random(in: 70...89.99, using: &random)
            let spent = Double.random(in: 50.01...79.99, using: &random)
            let nearCap = Double.random(in: 80...94.99, using: &random)
            let readings: [(initial: AlertMetric.Kind, next: AlertMetric.Kind, level: MetricLevel)] = [
                (.usedPercent(0, resetAt: nil), .usedPercent(low, resetAt: nil), .healthy),
                (.usedPercent(75, resetAt: nil), .usedPercent(low, resetAt: nil), .warned),
                (.usedPercent(100, resetAt: nil), .usedPercent(high, resetAt: nil), .critical),
                (.remainingFraction(0.25, resetAt: nil), .remainingFraction(1 - low / 100, resetAt: nil), .warned),
                (.remainingFraction(0, resetAt: nil), .remainingFraction(1 - high / 100, resetAt: nil), .critical),
                (.spendOfCap(spent: 85, cap: 100, currency: nil), .spendOfCap(spent: spent, cap: 100, currency: nil), .warned),
                (.spendOfCap(spent: 100, cap: 100, currency: nil), .spendOfCap(spent: nearCap, cap: 100, currency: nil), .critical)
            ]
            func metric(_ kind: AlertMetric.Kind) -> AlertMetric {
                AlertMetric(provider: .codex, poolKey: "codex:fixture", displayLabel: "fixture",
                            metricId: "quota", metricName: "Quota", kind: kind)
            }
            for reading in readings {
                let previous = evaluator.evaluate([metric(reading.initial)], state: [:]).state
                let next = metric(reading.next)
                let result = evaluator.evaluate([next], state: previous)
                try #require(result.events.isEmpty)
                try #require(result.state.level(for: next) == reading.level)
            }
        }
    }

    @Test func bitwardenCryptoRoundTrip() {
        Self.check { random, iteration in
            let lengths = [0, 1, 15, 16, 17, 31, 32, 33]
            let count = iteration < lengths.count ? lengths[iteration] : Int.random(in: 0...4096, using: &random)
            let key = BitwardenCrypto.VaultKey(enc: random.bytes(count: 32), mac: random.bytes(count: 32))
            let plain = random.bytes(count: count)
            let sealed = try BitwardenCrypto.seal(plain, key: key, iv: random.bytes(count: 16))
            try #require(BitwardenCrypto.open(sealed, key: key) == plain)
        }
    }

    @Test func claudeMergeIsIdempotent() {
        Self.check { random, _ in
            let credential = ClaudeCred(accessToken: "access-\(random.next())",
                                        refreshToken: Bool.random(using: &random) ? "refresh-\(random.next())" : nil,
                                        expiresAt: Bool.random(using: &random) ? Int64(bitPattern: random.next()) : nil,
                                        scopes: Bool.random(using: &random) ? ["user:profile", "user:usage"] : [])
            let existing = Data("""
            {"claudeAiOauth":{"accessToken":"old","refreshToken":"old"},
             "mcpOAuth":{"kept":\(random.next())},"future":[null,true]}
            """.utf8)
            let once = try ClaudeMerge.merge(existing: existing, newCred: credential)
            try #require(ClaudeMerge.merge(existing: once, newCred: credential) == once)
            try #require(ClaudeMerge.extractCred(from: once) == credential)
        }
    }
}
