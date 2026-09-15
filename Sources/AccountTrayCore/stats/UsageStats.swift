import Foundation

/// Coding-agent CLIs whose local session logs we mine for global usage stats.
public enum AgentCLI: String, Codable, Sendable, CaseIterable {
    case claudeCode, codex, antigravity, geminiCLI

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex:      return "Codex"
        case .antigravity:return "Antigravity"
        // The logs read are Gemini CLI's own (`~/.gemini/tmp`), which Antigravity does not write,
        // so the row keeps the CLI's name rather than the provider's new one.
        case .geminiCLI:  return "Gemini CLI (legacy)"
        }
    }
}

/// Token counts normalised to a **disjoint** convention across CLIs: `input` is
/// uncached prompt tokens only, cache reads/writes are counted separately, and
/// `output` includes reasoning (tracked as a subset in `reasoning`).
///
/// The raw logs disagree: Claude is already disjoint (`input_tokens` excludes cache),
/// while Codex is inclusive (`cached_input_tokens` ⊆ `input_tokens`), so the Codex
/// parser subtracts before filling this in.
public struct TokenTotals: Sendable, Codable, Equatable {
    public var input: Int64 = 0
    public var output: Int64 = 0
    public var cacheRead: Int64 = 0
    public var cacheWrite5m: Int64 = 0
    public var cacheWrite1h: Int64 = 0
    public var reasoning: Int64 = 0     // subset of `output`, not added to `total`

    public init(input: Int64 = 0, output: Int64 = 0, cacheRead: Int64 = 0,
                cacheWrite5m: Int64 = 0, cacheWrite1h: Int64 = 0, reasoning: Int64 = 0) {
        self.input = input; self.output = output; self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m; self.cacheWrite1h = cacheWrite1h
        self.reasoning = reasoning
    }

    public var cacheWrite: Int64 { cacheWrite5m + cacheWrite1h }
    public var total: Int64 { input + output + cacheRead + cacheWrite }

    public static func + (l: TokenTotals, r: TokenTotals) -> TokenTotals {
        TokenTotals(input: l.input + r.input, output: l.output + r.output,
                    cacheRead: l.cacheRead + r.cacheRead,
                    cacheWrite5m: l.cacheWrite5m + r.cacheWrite5m,
                    cacheWrite1h: l.cacheWrite1h + r.cacheWrite1h,
                    reasoning: l.reasoning + r.reasoning)
    }
    public static func += (l: inout TokenTotals, r: TokenTotals) { l = l + r }
}

/// One agent session (one transcript / rollout file).
public struct SessionStat: Sendable, Codable, Equatable {
    public var cli: AgentCLI
    public var id: String
    /// Codex spawns subagent threads into their own rollout files; counting them as
    /// sessions would inflate the count and deflate every per-session average.
    public var isSubagent: Bool
    public var start: Date
    public var end: Date
    public var tokens: TokenTotals
    /// Per-model token split, used for pricing (and for naming unpriced models).
    public var byModel: [String: TokenTotals]
    /// Cost the CLI itself recorded (Claude `cost-state.totalCostUSD`). Authoritative.
    public var measuredCostUSD: Double?
    /// Model API time the CLI itself recorded (Claude `cost-state.totalAPIDuration`).
    public var measuredAPIDurationMs: Int64?
    public var toolCalls: Int
    /// Peak prompt size actually sent (input + cache read + cache write), not the model's ceiling.
    public var maxContextTokens: Int64

    public var durationSec: Double { max(0, end.timeIntervalSince(start)) }

    public init(cli: AgentCLI, id: String, isSubagent: Bool = false,
                start: Date, end: Date, tokens: TokenTotals = TokenTotals(),
                byModel: [String: TokenTotals] = [:], measuredCostUSD: Double? = nil,
                measuredAPIDurationMs: Int64? = nil, toolCalls: Int = 0,
                maxContextTokens: Int64 = 0) {
        self.cli = cli; self.id = id; self.isSubagent = isSubagent
        self.start = start; self.end = end; self.tokens = tokens; self.byModel = byModel
        self.measuredCostUSD = measuredCostUSD; self.measuredAPIDurationMs = measuredAPIDurationMs
        self.toolCalls = toolCalls; self.maxContextTokens = maxContextTokens
    }
}

/// Rolled-up stats for one CLI (or for everything, see `UsageStatsSummary.total`).
public struct CLIStats: Sendable, Equatable {
    public var cli: AgentCLI?          // nil ⇒ the all-CLI total
    public var sessions: Int = 0       // top-level sessions only
    public var subagentSessions: Int = 0
    public var tokens = TokenTotals()
    public var costUSD: Double = 0
    /// Sessions whose model has no price in the table — excluded from `costUSD`.
    public var unpricedSessions: Int = 0
    public var unpricedModels: Set<String> = []
    /// Summed model API time, from the sessions that record it.
    public var apiDurationMs: Int64 = 0
    public var apiDurationSessions: Int = 0
    public var toolCalls: Int = 0
    public var durationsSec: [Double] = []
    public var contextSamples: [Int64] = []

    public init(cli: AgentCLI?) { self.cli = cli }

    /// Sessions counted for the per-session averages (top level + subagents, which do
    /// real work), so averages describe agent runs rather than only user-started ones.
    public var runs: Int { sessions + subagentSessions }
    public var avgToolCallsPerSession: Double { runs > 0 ? Double(toolCalls) / Double(runs) : 0 }
    public var avgDurationSec: Double {
        durationsSec.isEmpty ? 0 : durationsSec.reduce(0, +) / Double(durationsSec.count)
    }
    public var medianDurationSec: Double {
        guard !durationsSec.isEmpty else { return 0 }
        let s = durationsSec.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    public var avgContextTokens: Int64 {
        contextSamples.isEmpty ? 0 : contextSamples.reduce(0, +) / Int64(contextSamples.count)
    }
    /// Share of sessions that carry a measured API duration (the rest have none at all).
    public var apiDurationCoverage: Double {
        runs > 0 ? Double(apiDurationSessions) / Double(runs) : 0
    }
    /// Gemini CLI logs sessions but no token/cost telemetry; the UI must say "no data"
    /// rather than render zeros that read as "spent nothing".
    public var hasUsageData: Bool { tokens.total > 0 }

    public mutating func absorb(_ s: SessionStat, cost: SessionCost) {
        if s.isSubagent { subagentSessions += 1 } else { sessions += 1 }
        tokens += s.tokens
        costUSD += cost.usd
        if !cost.unpricedModels.isEmpty {
            unpricedSessions += 1
            unpricedModels.formUnion(cost.unpricedModels)
        }
        if let ms = s.measuredAPIDurationMs { apiDurationMs += ms; apiDurationSessions += 1 }
        toolCalls += s.toolCalls
        durationsSec.append(s.durationSec)
        if s.maxContextTokens > 0 { contextSamples.append(s.maxContextTokens) }
    }
}

public struct UsageStatsSummary: Sendable, Equatable {
    public var perCLI: [CLIStats]
    public var total: CLIStats
    public var filesScanned: Int
    /// Files actually re-read this pass (the rest came from the cache).
    public var reparsedFiles: Int
    public var generatedAt: Date
    /// Oldest session start seen — the window these totals cover.
    public var since: Date?

    public init(perCLI: [CLIStats], total: CLIStats, filesScanned: Int, reparsedFiles: Int = 0,
                generatedAt: Date = Date(), since: Date? = nil) {
        self.perCLI = perCLI; self.total = total; self.filesScanned = filesScanned
        self.reparsedFiles = reparsedFiles; self.generatedAt = generatedAt; self.since = since
    }

    public static func build(from sessions: [SessionStat], pricing: PricingTable,
                             filesScanned: Int, reparsedFiles: Int = 0,
                             now: Date = Date()) -> UsageStatsSummary {
        var byCLI: [AgentCLI: CLIStats] = [:]
        var total = CLIStats(cli: nil)
        var since: Date?
        for s in sessions {
            let cost = pricing.cost(for: s)
            byCLI[s.cli, default: CLIStats(cli: s.cli)].absorb(s, cost: cost)
            total.absorb(s, cost: cost)
            if since == nil || s.start < since! { since = s.start }
        }
        let ordered = AgentCLI.allCases.compactMap { byCLI[$0] }
        return UsageStatsSummary(perCLI: ordered, total: total, filesScanned: filesScanned,
                                 reparsedFiles: reparsedFiles, generatedAt: now, since: since)
    }
}
