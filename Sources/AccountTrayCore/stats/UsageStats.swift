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
public struct CLIStats: Sendable, Equatable, Codable {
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

/// The reporting period the usage window totals over.
///
/// **Per-session attribution:** a session counts in a range iff it *started* inside it; its whole
/// token/cost/time total lands there, even when it ran on past the range's start or into today.
/// Exact per-day totals would need the parsers to emit per-day buckets (a scan-cache version bump
/// and a full reparse); a session is short next to a 7- or 30-day range, so start-date attribution
/// is the chosen trade-off. It shows mostly on "Today": a session opened yesterday evening and
/// still running is not in it.
///
/// Bounded ranges are calendar days in `calendar`'s time zone, today included: `today` starts at
/// local midnight, `week` at midnight six days earlier, `month` 29 days earlier — so "Today" and
/// "7 days" agree on where a day starts.
public enum UsageStatsRange: String, Codable, Sendable, CaseIterable {
    case today, week, month, all

    public var title: String {
        switch self {
        case .today: return "Today"
        case .week:  return "7 days"
        case .month: return "30 days"
        case .all:   return "All"
        }
    }

    /// Calendar days covered, today included; nil ⇒ unbounded.
    var days: Int? {
        switch self {
        case .today: return 1
        case .week:  return 7
        case .month: return 30
        case .all:   return nil
        }
    }

    /// Earliest session start the range admits; nil for `all`.
    public func lowerBound(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let days else { return nil }
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(days - 1), to: today)
    }

    /// Per-session attribution (see the type doc): only the start date decides.
    public func contains(_ s: SessionStat, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let lower = lowerBound(now: now, calendar: calendar) else { return true }
        return s.start >= lower
    }
}

public struct UsageStatsSummary: Sendable, Equatable, Codable {
    public var perCLI: [CLIStats]
    public var total: CLIStats
    public var filesScanned: Int
    /// Files actually re-read this pass (the rest came from the cache).
    public var reparsedFiles: Int
    public var generatedAt: Date
    /// The period these totals were filtered to.
    public var range: UsageStatsRange
    /// Oldest session start seen *within `range`* — the span the totals actually cover.
    public var since: Date?

    public init(perCLI: [CLIStats], total: CLIStats, filesScanned: Int, reparsedFiles: Int = 0,
                generatedAt: Date = Date(), range: UsageStatsRange = .all, since: Date? = nil) {
        self.perCLI = perCLI; self.total = total; self.filesScanned = filesScanned
        self.reparsedFiles = reparsedFiles; self.generatedAt = generatedAt
        self.range = range; self.since = since
    }

    /// Rolls `sessions` up, keeping only those `range` admits (per-session attribution, see
    /// `UsageStatsRange`). The filter applies to every figure, the per-CLI cards included.
    public static func build(from sessions: [SessionStat], pricing: PricingTable,
                             filesScanned: Int, reparsedFiles: Int = 0,
                             now: Date = Date(), range: UsageStatsRange = .all,
                             calendar: Calendar = .current) -> UsageStatsSummary {
        var byCLI: [AgentCLI: CLIStats] = [:]
        var total = CLIStats(cli: nil)
        var since: Date?
        for s in sessions where range.contains(s, now: now, calendar: calendar) {
            let cost = pricing.cost(for: s)
            byCLI[s.cli, default: CLIStats(cli: s.cli)].absorb(s, cost: cost)
            total.absorb(s, cost: cost)
            if since == nil || s.start < since! { since = s.start }
        }
        let ordered = AgentCLI.allCases.compactMap { byCLI[$0] }
        return UsageStatsSummary(perCLI: ordered, total: total, filesScanned: filesScanned,
                                 reparsedFiles: reparsedFiles, generatedAt: now, range: range,
                                 since: since)
    }
}

/// The last scan's summaries, one per `UsageStatsRange`, persisted so the usage window has numbers
/// the moment it opens after a relaunch — the scan that refreshes them walks gigabytes of logs.
/// All four ranges are kept so switching the picker before that scan finishes is instant too.
///
/// A separate file from the per-file scan cache: that one is megabytes of `SessionStat`s that have
/// to be decoded in full before anything can be summed; this one holds only the roll-ups (plus the
/// per-run duration and context samples the medians need), a fraction of that size.
public struct UsageStatsSnapshot: Sendable, Equatable, Codable {
    public static let currentVersion = 1

    public var version: Int = UsageStatsSnapshot.currentVersion
    public var generatedAt: Date
    /// Keyed by `UsageStatsRange.rawValue`, so the file reads as `{"today": …, "week": …}`.
    public var summaries: [String: UsageStatsSummary]

    public init(generatedAt: Date, summaries: [UsageStatsRange: UsageStatsSummary]) {
        self.generatedAt = generatedAt
        self.summaries = Dictionary(uniqueKeysWithValues: summaries.map { ($0.key.rawValue, $0.value) })
    }

    /// Every range, built from one pass over `sessions`.
    public static func build(from sessions: [SessionStat], pricing: PricingTable,
                             filesScanned: Int, reparsedFiles: Int = 0, now: Date = Date(),
                             calendar: Calendar = .current) -> UsageStatsSnapshot {
        var out: [UsageStatsRange: UsageStatsSummary] = [:]
        for r in UsageStatsRange.allCases {
            out[r] = UsageStatsSummary.build(from: sessions, pricing: pricing,
                                             filesScanned: filesScanned, reparsedFiles: reparsedFiles,
                                             now: now, range: r, calendar: calendar)
        }
        return UsageStatsSnapshot(generatedAt: now, summaries: out)
    }

    /// The summary for `range`, or nil when this snapshot cannot stand for it: a `today` taken on
    /// an earlier calendar day is yesterday's "Today", and is dropped rather than shown.
    public func summary(for range: UsageStatsRange, now: Date = Date(),
                        calendar: Calendar = .current) -> UsageStatsSummary? {
        if range == .today, !calendar.isDate(generatedAt, inSameDayAs: now) { return nil }
        return summaries[range.rawValue]
    }

    public static func load(from url: URL?) -> UsageStatsSnapshot? {
        guard let url, let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(UsageStatsSnapshot.self, from: data),
              s.version == currentVersion
        else { return nil }
        return s
    }

    public func save(to url: URL?) {
        guard let url, let data = try? JSONEncoder().encode(self) else { return }
        try? AtomicFile.write(data, to: url, mode: 0o644, directoryMode: 0o755, backup: false)
    }
}
