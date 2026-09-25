import Testing
import Foundation
import SQLite3
@testable import AccountTrayCore

// Fixtures mirror the real log shapes (verified against ~/.claude, ~/.codex, ~/.gemini) but the
// tests never read those directories — every root is injected.

private func tempDir(_ name: String) throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func write(_ lines: [String], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
}

// MARK: - Line scanning

@Test func fastISOParseMatchesFoundation() throws {
    let samples = ["2026-08-20T13:31:44.751Z", "2026-01-02T00:00:00Z",
                   "2026-12-31T23:59:59.999Z", "2026-03-18T22:06:47+02:00"]
    for s in samples {
        let line = Data("{\"timestamp\":\"\(s)\"}".utf8)
        let parsed = try #require(JSONLScan.timestamp(line))
        let expected = try #require(DateParse.iso(s))
        #expect(abs(parsed.timeIntervalSince1970 - expected.timeIntervalSince1970) < 0.002)
    }
}

@Test func readerSplitsLinesAcrossChunkBoundaries() throws {
    let dir = try tempDir("jsonl")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("big.jsonl")
    // Lines far larger than one read chunk, to exercise the rolling buffer.
    let pad = String(repeating: "x", count: 700_000)
    try write((0..<4).map { "{\"i\":\($0),\"pad\":\"\(pad)\"}" }, to: file)
    var seen: [Int] = []
    try JSONLReader(url: file).forEachLine { line in
        let obj = try #require(JSONLScan.object(line))
        seen.append(Int(JSONLScan.int(obj["i"])))
    }
    #expect(seen == [0, 1, 2, 3])
}

// MARK: - Claude transcripts

/// One API message is written as several `assistant` records (one per content block), each
/// repeating the *full* usage object. Counting records instead of messages nearly doubles
/// every number.
@Test func claudeCountsOneMessageOnceAcrossSplitRecords() throws {
    let dir = try tempDir("claude")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("sess-1.jsonl")
    let usage = """
        {"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":1000,\
        "cache_creation_input_tokens":200,"cache_creation":{"ephemeral_1h_input_tokens":200,\
        "ephemeral_5m_input_tokens":0},"output_tokens_details":{"thinking_tokens":20}}
        """
    func record(_ ts: String, _ blocks: String) -> String {
        """
        {"type":"assistant","timestamp":"\(ts)","requestId":"req_1","message":\
        {"id":"msg_1","model":"claude-sonnet-5","content":[\(blocks)],"usage":\(usage)}}
        """
    }
    try write([
        "{\"type\":\"user\",\"timestamp\":\"2026-09-01T10:00:00.000Z\",\"message\":{\"role\":\"user\"}}",
        record("2026-09-01T10:00:05.000Z", "{\"type\":\"thinking\",\"thinking\":\"\"}"),
        record("2026-09-01T10:00:05.000Z", "{\"type\":\"tool_use\",\"id\":\"toolu_a\"}"),
        record("2026-09-01T10:00:05.000Z", "{\"type\":\"tool_use\",\"id\":\"toolu_b\"}"),
        "{\"type\":\"user\",\"timestamp\":\"2026-09-01T10:01:00.000Z\",\"message\":{\"role\":\"user\"}}",
    ], to: file)

    let s = try #require(try ClaudeTranscriptParser.parse(fileURL: file))
    #expect(s.cli == .claudeCode)
    #expect(s.id == "sess-1")
    #expect(s.tokens.input == 100)
    #expect(s.tokens.output == 50)
    #expect(s.tokens.cacheRead == 1000)
    #expect(s.tokens.cacheWrite1h == 200)
    #expect(s.tokens.cacheWrite5m == 0)
    #expect(s.tokens.reasoning == 20)
    #expect(s.tokens.total == 1350)
    #expect(s.toolCalls == 2)                      // parallel calls counted, replays not
    #expect(s.maxContextTokens == 1300)            // input + cache read + cache write
    #expect(s.durationSec == 60)
}

/// Reproduces a real `cost-state` record: the pricing table must land on the same cent.
@Test func claudePricingMatchesRecordedCostState() throws {
    let sonnet = TokenTotals(input: 44, output: 3919, cacheRead: 1_126_118,
                             cacheWrite5m: 0, cacheWrite1h: 62_276)
    let haiku = TokenTotals(input: 919, output: 14)
    let table = PricingTable()
    let sonnetCost = try #require(table.rate(for: "claude-sonnet-5")).cost(sonnet)
    let haikuCost = try #require(table.rate(for: "claude-haiku-4-5-20251001")).cost(haiku)
    #expect(abs(sonnetCost - 0.5136056) < 0.000001)
    #expect(abs(haikuCost - 0.000989) < 0.000001)
}

@Test func claudePrefersRecordedCostAndAPIDuration() throws {
    let dir = try tempDir("claude")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("sess-2.jsonl")
    try write([
        """
        {"type":"assistant","timestamp":"2026-09-01T10:00:05.000Z","message":{"id":"msg_1",\
        "model":"claude-opus-5","content":[],"usage":{"input_tokens":10,"output_tokens":10}}}
        """,
        """
        {"type":"cost-state","timestamp":"2026-09-01T10:05:00.000Z","totalCostUSD":1.25,\
        "totalAPIDuration":74490,"totalAPIDurationWithoutRetries":74470,"totalDuration":300000,\
        "startTime":1788104761298}
        """,
    ], to: file)

    let s = try #require(try ClaudeTranscriptParser.parse(fileURL: file))
    #expect(s.measuredCostUSD == 1.25)
    #expect(s.measuredAPIDurationMs == 74470)      // retries excluded
    let cost = PricingTable().cost(for: s)
    #expect(cost.measured)
    #expect(cost.usd == 1.25)                       // table not consulted
}

@Test func claudeSkipsTranscriptsWithoutAssistantTurns() throws {
    let dir = try tempDir("claude")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("empty.jsonl")
    try write(["{\"type\":\"user\",\"timestamp\":\"2026-09-01T10:00:00.000Z\"}"], to: file)
    #expect(try ClaudeTranscriptParser.parse(fileURL: file) == nil)
}

// MARK: - Codex rollouts

/// Codex reports cumulative totals with cached tokens *inside* `input_tokens`; summing events
/// or forgetting to subtract the cached part both produce badly wrong numbers.
@Test func codexUsesLastCumulativeTotalAndDisjointsCachedTokens() throws {
    let dir = try tempDir("codex")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("rollout-a.jsonl")
    func tokenCount(_ ts: String, _ input: Int, _ cached: Int, _ output: Int, _ last: Int) -> String {
        """
        {"timestamp":"\(ts)","type":"event_msg","payload":{"type":"token_count","info":\
        {"total_token_usage":{"input_tokens":\(input),"cached_input_tokens":\(cached),\
        "cache_write_input_tokens":0,"output_tokens":\(output),"reasoning_output_tokens":10,\
        "total_tokens":\(input + output)},"last_token_usage":{"input_tokens":\(last)},\
        "model_context_window":258400}}}
        """
    }
    try write([
        """
        {"timestamp":"2026-09-01T10:00:00.000Z","type":"session_meta","payload":\
        {"id":"thread-1","cli_version":"0.153.4","thread_source":"user"}}
        """,
        """
        {"timestamp":"2026-09-01T10:00:01.000Z","type":"turn_context","payload":\
        {"model":"gpt-6-astra"}}
        """,
        tokenCount("2026-09-01T10:00:10.000Z", 20983, 11008, 266, 20983),
        tokenCount("2026-09-01T10:00:20.000Z", 47605, 31232, 586, 26622),
        """
        {"timestamp":"2026-09-01T10:00:21.000Z","type":"response_item","payload":\
        {"type":"custom_tool_call","call_id":"call_1"}}
        """,
        """
        {"timestamp":"2026-09-01T10:00:22.000Z","type":"response_item","payload":\
        {"type":"custom_tool_call_output","call_id":"call_1"}}
        """,
        """
        {"timestamp":"2026-09-01T10:00:30.000Z","type":"response_item","payload":\
        {"type":"function_call","call_id":"call_2"}}
        """,
    ], to: file)

    let s = try #require(try CodexRolloutParser.parse(fileURL: file))
    #expect(s.cli == .codex)
    #expect(s.id == "thread-1")
    #expect(!s.isSubagent)
    #expect(s.tokens.input == 47605 - 31232)       // cached subtracted out
    #expect(s.tokens.cacheRead == 31232)
    #expect(s.tokens.output == 586)
    #expect(s.tokens.total == 48191)               // == codex's own total_tokens
    #expect(s.byModel["gpt-6-astra"]?.total == 48191)
    #expect(s.toolCalls == 2)                      // outputs are not calls
    #expect(s.maxContextTokens == 26622)           // prompt size, not the 258400 ceiling
    #expect(s.measuredAPIDurationMs == nil)        // Codex records no API time
    #expect(s.durationSec == 30)
}

@Test func codexFlagsSubagentThreads() throws {
    let dir = try tempDir("codex")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("rollout-sub.jsonl")
    try write([
        """
        {"timestamp":"2026-09-01T10:00:00.000Z","type":"session_meta","payload":{"id":"thread-2",\
        "thread_source":"subagent","source":{"subagent":{"thread_spawn":{"depth":1}}}}}
        """,
        """
        {"timestamp":"2026-09-01T10:00:10.000Z","type":"event_msg","payload":{"type":"token_count",\
        "info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":5,\
        "total_tokens":105}}}}
        """,
    ], to: file)
    let s = try #require(try CodexRolloutParser.parse(fileURL: file))
    #expect(s.isSubagent)
}

// MARK: - Gemini chats

/// The stats row is fed by Gemini CLI's own logs under `~/.gemini/tmp`, not by Antigravity, so it
/// must not borrow the provider's new display name. The raw value is the usage-cache key and stays.
@Test func geminiStatsRowIsLabelledAsTheLegacyCLIItReads() {
    #expect(AgentCLI.geminiCLI.displayName == "Gemini CLI (legacy)")
    #expect(AgentCLI.geminiCLI.rawValue == "geminiCLI")
}

@Test func geminiDedupesRecordsAndFoldsThinkingIntoOutput() throws {
    let dir = try tempDir("gemini")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("session-x.jsonl")
    let record = """
        {"id":"rec-1","timestamp":"2026-09-01T10:00:05.000Z","type":"gemini",\
        "tokens":{"input":12991,"output":55,"cached":991,"thoughts":222,"tool":0,"total":13268},\
        "model":"gemini-3-flash-preview"}
        """
    let withTools = """
        {"id":"rec-1","timestamp":"2026-09-01T10:00:06.000Z","type":"gemini",\
        "tokens":{"input":12991,"output":55,"cached":991,"thoughts":222,"tool":0,"total":13268},\
        "model":"gemini-3-flash-preview","toolCalls":[{"id":"tc_1","name":"x"},{"id":"tc_2","name":"y"}]}
        """
    try write([
        """
        {"sessionId":"sess-g","projectHash":"h","startTime":"2026-09-01T10:00:00.000Z",\
        "lastUpdated":"2026-09-01T10:00:06.000Z","kind":"main"}
        """,
        record, withTools,
    ], to: file)

    let s = try #require(try GeminiChatParser.parse(fileURL: file))
    #expect(s.id == "sess-g")
    #expect(s.tokens.input == 12000)               // cached split out
    #expect(s.tokens.cacheRead == 991)
    #expect(s.tokens.output == 277)                // output + thoughts + tool
    #expect(s.tokens.reasoning == 222)
    #expect(s.toolCalls == 2)
    #expect(s.maxContextTokens == 12991)
}

@Test func antigravityDatabaseExposesGenerationTokenAccounting() throws {
    let dir = try tempDir("antigravity")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("conversation.db")
    var db: OpaquePointer?
    #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    #expect(sqlite3_exec(db, "CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB); CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);", nil, nil, nil) == SQLITE_OK)
    let blob = agBytes(1, agEvent(model: "gemini-3.1-pro", input: 20, output: 7,
                                  cached: 3, system: 5, timestamp: 1_800_000_000))
    var stmt: OpaquePointer?
    #expect(sqlite3_prepare_v2(db, "INSERT INTO gen_metadata(idx,data) VALUES(0,?)", -1, &stmt, nil) == SQLITE_OK)
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    _ = blob.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
    #expect(sqlite3_step(stmt) == SQLITE_DONE)
    sqlite3_finalize(stmt)
    sqlite3_close(db); db = nil

    let session = try #require(try AntigravityDBParser.parse(fileURL: file))
    #expect(session.cli == .antigravity)
    #expect(session.tokens == TokenTotals(input: 25, output: 7, cacheRead: 3))
    #expect(session.byModel["gemini-3.1-pro"] == session.tokens)
    #expect(session.maxContextTokens == 28)
}

private func agVarint(_ value: UInt64) -> [UInt8] {
    var value = value, out: [UInt8] = []
    repeat { var byte = UInt8(value & 0x7f); value >>= 7; if value != 0 { byte |= 0x80 }; out.append(byte) }
    while value != 0
    return out
}
private func agNumber(_ field: UInt32, _ value: UInt64) -> [UInt8] {
    agVarint(UInt64(field) << 3) + agVarint(value)
}
private func agBytes(_ field: UInt32, _ bytes: [UInt8]) -> [UInt8] {
    agVarint(UInt64(field) << 3 | 2) + agVarint(UInt64(bytes.count)) + bytes
}
private func agEvent(model: String, input: UInt64, output: UInt64, cached: UInt64,
                     system: UInt64, timestamp: UInt64) -> [UInt8] {
    let usage = agNumber(1, system) + agNumber(2, input) + agNumber(3, output) + agNumber(5, cached)
    let clock = agBytes(4, agNumber(1, timestamp))
    return agBytes(19, Array(model.utf8)) + agBytes(4, usage) + agBytes(9, clock)
}

// MARK: - Pricing

@Test func pricingUsesLongestPrefixAndFlagsUnknownModels() throws {
    let table = PricingTable()
    #expect(table.rate(for: "claude-sonnet-5")?.input == 2)
    #expect(table.rate(for: "claude-sonnet-4-6")?.input == 3)          // longer prefix wins
    #expect(table.rate(for: "claude-haiku-4-5-20251001")?.output == 5) // dated snapshot
    #expect(table.rate(for: "gpt-6-astra") == nil)

    let s = SessionStat(cli: .codex, id: "x", start: .now, end: .now,
                        byModel: ["gpt-6-astra": TokenTotals(input: 1_000_000, output: 1_000_000),
                                  "claude-opus-5": TokenTotals(input: 1_000_000)])
    let cost = table.cost(for: s)
    #expect(cost.usd == 5)                          // only the priced half
    #expect(cost.unpricedModels == ["gpt-6-astra"])
    #expect(!cost.measured)
}

@Test func pricingOverrideFileAddsModelsAndInheritsCacheMultipliers() throws {
    let dir = try tempDir("pricing")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pricing.json")
    try #"{"gpt-6-astra":{"input":1.25,"output":10.0}}"#.write(to: url, atomically: true,
                                                               encoding: .utf8)
    let table = PricingTable.load(overridesURL: url)
    let rate = try #require(table.rate(for: "gpt-6-astra"))
    #expect(rate.input == 1.25)
    #expect(abs(rate.cacheRead - 0.125) < 1e-9)     // 0.1× input by default
    #expect(table.rate(for: "claude-opus-5")?.input == 5)  // built-ins survive
}

// MARK: - Aggregation

@Test func summaryKeepsSubagentsOutOfSessionCountButInsideTotals() throws {
    let base = Date(timeIntervalSince1970: 1_780_000_000)
    let sessions = [
        SessionStat(cli: .codex, id: "a", isSubagent: false, start: base,
                    end: base.addingTimeInterval(100),
                    tokens: TokenTotals(input: 10), byModel: ["claude-opus-5": TokenTotals(input: 10)],
                    toolCalls: 4, maxContextTokens: 500),
        SessionStat(cli: .codex, id: "b", isSubagent: true, start: base,
                    end: base.addingTimeInterval(300),
                    tokens: TokenTotals(input: 20), byModel: ["claude-opus-5": TokenTotals(input: 20)],
                    toolCalls: 6, maxContextTokens: 1500),
        SessionStat(cli: .claudeCode, id: "c", isSubagent: false, start: base,
                    end: base.addingTimeInterval(20_000),
                    tokens: TokenTotals(output: 5), byModel: ["claude-opus-5": TokenTotals(output: 5)],
                    measuredAPIDurationMs: 4000, toolCalls: 1, maxContextTokens: 100),
    ]
    let s = UsageStatsSummary.build(from: sessions, pricing: PricingTable(), filesScanned: 3)
    let codex = try #require(s.perCLI.first { $0.cli == .codex })
    #expect(codex.sessions == 1)
    #expect(codex.subagentSessions == 1)
    #expect(codex.tokens.input == 30)               // subagent work still counted
    #expect(codex.avgToolCallsPerSession == 5)      // 10 calls / 2 runs
    #expect(codex.avgContextTokens == 1000)
    #expect(codex.apiDurationCoverage == 0)
    let claude = try #require(s.perCLI.first { $0.cli == .claudeCode })
    #expect(claude.apiDurationMs == 4000)
    #expect(claude.apiDurationCoverage == 1)
    // One long idle session must not become "the average session": the median stays honest.
    #expect(s.total.avgDurationSec > 6000)
    #expect(s.total.medianDurationSec == 300)
    #expect(s.since == base)
}

// MARK: - Ranges

private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

/// 2026-09-25 15:00:00 UTC.
private let rangeNow = Date(timeIntervalSince1970: 1_790_348_400)

private func session(_ cli: AgentCLI, _ id: String, start: Date, hours: Double = 1,
                     input: Int64) -> SessionStat {
    SessionStat(cli: cli, id: id, start: start, end: start.addingTimeInterval(hours * 3600),
                tokens: TokenTotals(input: input), byModel: ["claude-opus-5": TokenTotals(input: input)])
}

@Test func rangeBoundsAreCalendarDaysIncludingToday() throws {
    let midnight = utc.startOfDay(for: rangeNow)
    #expect(midnight == Date(timeIntervalSince1970: 1_790_294_400))
    #expect(UsageStatsRange.today.lowerBound(now: rangeNow, calendar: utc) == midnight)
    #expect(UsageStatsRange.week.lowerBound(now: rangeNow, calendar: utc)
            == midnight.addingTimeInterval(-6 * 86_400))
    #expect(UsageStatsRange.month.lowerBound(now: rangeNow, calendar: utc)
            == midnight.addingTimeInterval(-29 * 86_400))
    #expect(UsageStatsRange.all.lowerBound(now: rangeNow, calendar: utc) == nil)
}

@Test func rangeFiltersEveryTotalByStartDate() throws {
    let midnight = utc.startOfDay(for: rangeNow)
    let sessions = [
        session(.claudeCode, "today", start: midnight.addingTimeInterval(3600), input: 1),
        // Started 1 s before today and ran on into it: per-session attribution puts it wholly
        // in yesterday, so it is out of Today.
        session(.claudeCode, "overnight", start: midnight.addingTimeInterval(-1), hours: 10, input: 10),
        session(.codex, "5d", start: midnight.addingTimeInterval(-5 * 86_400), input: 100),
        session(.codex, "20d", start: midnight.addingTimeInterval(-20 * 86_400), input: 1000),
        session(.claudeCode, "60d", start: midnight.addingTimeInterval(-60 * 86_400), input: 10_000),
    ]
    func build(_ r: UsageStatsRange) -> UsageStatsSummary {
        UsageStatsSummary.build(from: sessions, pricing: PricingTable(), filesScanned: 5,
                                now: rangeNow, range: r, calendar: utc)
    }

    let today = build(.today)
    #expect(today.range == .today)
    #expect(today.total.tokens.input == 1)
    #expect(today.total.sessions == 1)
    #expect(today.perCLI.map(\.cli) == [.claudeCode])      // per-CLI cards filtered too
    #expect(today.since == midnight.addingTimeInterval(3600))
    #expect(today.filesScanned == 5)                        // scan facts are not range-scoped

    let week = build(.week)
    #expect(week.total.tokens.input == 111)
    #expect(week.perCLI.first { $0.cli == .codex }?.tokens.input == 100)
    #expect(week.perCLI.first { $0.cli == .claudeCode }?.sessions == 2)

    #expect(build(.month).total.tokens.input == 1111)

    let all = build(.all)
    #expect(all.total.tokens.input == 11_111)
    #expect(all.since == midnight.addingTimeInterval(-60 * 86_400))
    // `.all` is the legacy, unfiltered build.
    #expect(all == UsageStatsSummary.build(from: sessions, pricing: PricingTable(), filesScanned: 5,
                                           now: rangeNow))

    let empty = UsageStatsSummary.build(from: [sessions[4]], pricing: PricingTable(),
                                        filesScanned: 1, now: rangeNow, range: .today, calendar: utc)
    #expect(empty.perCLI.isEmpty)
    #expect(empty.total.tokens.total == 0)
    #expect(empty.since == nil)
}

@Test func summarySnapshotRoundTripsThroughAnInjectedFile() throws {
    let dir = try tempDir("snapshot")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("nested/usage-stats-summary.json")
    let midnight = utc.startOfDay(for: rangeNow)
    let sessions = [
        session(.claudeCode, "a", start: midnight.addingTimeInterval(60), input: 7),
        session(.codex, "b", start: midnight.addingTimeInterval(-3 * 86_400), input: 70),
    ]
    // A non-integral timestamp: the default date strategy must keep sub-second precision.
    let now = rangeNow.addingTimeInterval(0.123)
    let snap = UsageStatsSnapshot.build(from: sessions, pricing: PricingTable(), filesScanned: 2,
                                        reparsedFiles: 1, now: now, calendar: utc)
    #expect(Set(snap.summaries.keys) == Set(UsageStatsRange.allCases.map(\.rawValue)))

    snap.save(to: url)
    let loaded = try #require(UsageStatsSnapshot.load(from: url))
    #expect(loaded == snap)
    #expect(loaded.summary(for: .today, now: now, calendar: utc)?.total.tokens.input == 7)
    #expect(loaded.summary(for: .week, now: now, calendar: utc)?.total.tokens.input == 77)

    // Yesterday's "Today" is not today's.
    let tomorrow = now.addingTimeInterval(86_400)
    #expect(loaded.summary(for: .today, now: tomorrow, calendar: utc) == nil)
    #expect(loaded.summary(for: .all, now: tomorrow, calendar: utc) != nil)

    #expect(UsageStatsSnapshot.load(from: dir.appendingPathComponent("missing.json")) == nil)
    #expect(UsageStatsSnapshot.load(from: nil) == nil)
    var stale = snap; stale.version = 0
    stale.save(to: url)
    #expect(UsageStatsSnapshot.load(from: url) == nil)       // unknown version ⇒ ignored
}

@Test func scanSessionsReportsCancellationAsIncomplete() throws {
    let root = try tempDir("scan-cancel")
    defer { try? FileManager.default.removeItem(at: root) }
    let claudeRoot = root.appendingPathComponent("claude/projects")
    try write([#"{"type":"user","timestamp":"2026-09-01T10:00:00.000Z"}"#],
              to: claudeRoot.appendingPathComponent("p/s.jsonl"))
    let scanner = UsageStatsScanner(
        roots: .init(claudeProjects: claudeRoot, codexSessions: nil, geminiTmp: nil))
    #expect(scanner.scanSessions().completed)
    #expect(!scanner.scanSessions(isCancelled: { true }).completed)
}

// MARK: - Scanner

@Test func scannerCachesUnchangedFilesAndReparsesOnlyChangedOnes() throws {
    let root = try tempDir("scan")
    defer { try? FileManager.default.removeItem(at: root) }
    let claudeRoot = root.appendingPathComponent("claude/projects")
    let codexRoot = root.appendingPathComponent("codex/sessions")
    let cache = root.appendingPathComponent("cache.json")

    let claudeFile = claudeRoot.appendingPathComponent("proj/sess-1.jsonl")
    try write([
        """
        {"type":"assistant","timestamp":"2026-09-01T10:00:05.000Z","message":{"id":"msg_1",\
        "model":"claude-opus-5","content":[{"type":"tool_use","id":"toolu_a"}],\
        "usage":{"input_tokens":1000,"output_tokens":100}}}
        """,
    ], to: claudeFile)
    try write([
        """
        {"timestamp":"2026-09-01T11:00:00.000Z","type":"session_meta","payload":{"id":"t1",\
        "thread_source":"user"}}
        """,
        """
        {"timestamp":"2026-09-01T11:00:10.000Z","type":"event_msg","payload":{"type":"token_count",\
        "info":{"total_token_usage":{"input_tokens":500,"cached_input_tokens":100,\
        "output_tokens":50,"total_tokens":550}}}}
        """,
    ], to: codexRoot.appendingPathComponent("2026/09/01/rollout-1.jsonl"))

    let scanner = UsageStatsScanner(
        roots: .init(claudeProjects: claudeRoot, codexSessions: codexRoot, geminiTmp: nil),
        cacheURL: cache)

    let first = scanner.scan()
    #expect(first.total.sessions == 2)
    #expect(first.total.tokens.total == 1650)
    #expect(first.reparsedFiles == 2)

    let second = scanner.scan()
    #expect(second.reparsedFiles == 0)               // nothing re-read
    #expect(second.total.tokens == first.total.tokens)

    // A new file is the only thing re-parsed on the next pass.
    try write([
        """
        {"type":"assistant","timestamp":"2026-09-02T10:00:05.000Z","message":{"id":"msg_2",\
        "model":"claude-opus-5","content":[],"usage":{"input_tokens":7,"output_tokens":3}}}
        """,
    ], to: claudeRoot.appendingPathComponent("proj/sess-2.jsonl"))
    let third = scanner.scan()
    #expect(third.reparsedFiles == 1)
    #expect(third.total.sessions == 3)
    #expect(third.total.tokens.total == 1660)
}

@Test func scannerIgnoresMissingRoots() throws {
    let scanner = UsageStatsScanner(
        roots: .init(claudeProjects: URL(fileURLWithPath: "/nonexistent/claude"),
                     codexSessions: nil, geminiTmp: nil),
        cacheURL: nil)
    let s = scanner.scan()
    #expect(s.filesScanned == 0)
    #expect(s.total.sessions == 0)
}
