import Foundation

/// Turns one Claude Code transcript (`~/.claude/projects/<slug>/<sessionId>.jsonl`)
/// into a `SessionStat`.
///
/// Two traps this parser exists to avoid:
///
/// 1. **One API message is written as several `assistant` records** — one per content block —
///    and every one of them repeats the *full* `usage` object. Summing records instead of
///    de-duplicating by `message.id` roughly doubles every token and cost figure (measured:
///    14.5k duplicate records against 16.2k distinct ones in a 150-file sample).
/// 2. **Claude's token fields are disjoint**: `input_tokens` excludes both cache reads and
///    cache writes, so the real prompt size is their sum, not `input_tokens`.
///
/// Recent Claude Code versions also append `cost-state` records carrying the CLI's own
/// `totalCostUSD` / `totalAPIDuration`; those are preferred where present (~26% of files here)
/// and the token scan still supplies context size and per-model splits for the rest.
public enum ClaudeTranscriptParser {
    private static let assistantNeedle = Array("\"assistant\"".utf8)
    private static let costStateNeedle = Array("\"cost-state\"".utf8)
    private static let toolUseNeedle = Array("\"tool_use\"".utf8)

    public static func parse(fileURL: URL) throws -> SessionStat? {
        var first: Date?
        var last: Date?
        var tokens = TokenTotals()
        var byModel: [String: TokenTotals] = [:]
        var seenMessageIDs = Set<String>()
        var toolUseIDs = Set<String>()
        var maxContext: Int64 = 0
        var costUSD: Double?
        var apiDurationMs: Int64?
        var costStateDurationMs: Int64?
        var costStateStart: Date?
        var sawAssistant = false

        try JSONLReader(url: fileURL).forEachLine { line in
            if let ts = JSONLScan.timestamp(line) {
                if first == nil || ts < first! { first = ts }
                if last == nil || ts > last! { last = ts }
            }
            let isCostState = JSONLScan.contains(line, costStateNeedle)
            let maybeAssistant = JSONLScan.contains(line, assistantNeedle)
            guard isCostState || maybeAssistant else { return }
            guard let obj = JSONLScan.object(line) else { return }

            switch obj["type"] as? String {
            case "cost-state":
                // Written repeatedly with running totals; the last one wins.
                if let c = obj["totalCostUSD"] as? Double { costUSD = c }
                let api = JSONLScan.int(obj["totalAPIDurationWithoutRetries"] ?? obj["totalAPIDuration"])
                if api > 0 { apiDurationMs = api }
                let dur = JSONLScan.int(obj["totalDuration"])
                if dur > 0 { costStateDurationMs = dur }
                if let ms = obj["startTime"] as? Double, ms > 0 {
                    costStateStart = Date(timeIntervalSince1970: ms / 1000)
                }
            case "assistant":
                sawAssistant = true
                guard let msg = obj["message"] as? [String: Any] else { return }
                let content = msg["content"] as? [[String: Any]] ?? []
                // Tool calls are counted by block id, so parallel calls in one message
                // count once each while replayed records don't count twice.
                for block in content where block["type"] as? String == "tool_use" {
                    if let id = block["id"] as? String { toolUseIDs.insert(id) }
                    else { toolUseIDs.insert(UUID().uuidString) }
                }
                let messageID = (msg["id"] as? String) ?? (obj["requestId"] as? String)
                if let messageID {
                    guard seenMessageIDs.insert(messageID).inserted else { return }
                }
                guard let usage = msg["usage"] as? [String: Any] else { return }
                let model = (msg["model"] as? String) ?? "unknown"
                var t = TokenTotals()
                t.input = JSONLScan.int(usage["input_tokens"])
                t.output = JSONLScan.int(usage["output_tokens"])
                t.cacheRead = JSONLScan.int(usage["cache_read_input_tokens"])
                let created = JSONLScan.int(usage["cache_creation_input_tokens"])
                if let split = usage["cache_creation"] as? [String: Any] {
                    // 1h cache writes are billed at 2× input, 5m at 1.25× — the split matters.
                    t.cacheWrite1h = JSONLScan.int(split["ephemeral_1h_input_tokens"])
                    t.cacheWrite5m = JSONLScan.int(split["ephemeral_5m_input_tokens"])
                    let accounted = t.cacheWrite1h + t.cacheWrite5m
                    if accounted < created { t.cacheWrite5m += created - accounted }
                } else {
                    t.cacheWrite5m = created
                }
                if let d = usage["output_tokens_details"] as? [String: Any] {
                    t.reasoning = JSONLScan.int(d["thinking_tokens"])
                }
                tokens += t
                byModel[model, default: TokenTotals()] += t
                maxContext = max(maxContext, t.input + t.cacheRead + t.cacheWrite)
            default:
                return
            }
        }

        guard sawAssistant, var start = costStateStart ?? first else { return nil }
        var end = last ?? start
        if let ms = costStateDurationMs, ms > 0 {
            end = max(end, start.addingTimeInterval(Double(ms) / 1000))
        }
        if end < start { swap(&start, &end) }

        let id = fileURL.deletingPathExtension().lastPathComponent
        return SessionStat(cli: .claudeCode, id: id, isSubagent: false,
                           start: start, end: end, tokens: tokens, byModel: byModel,
                           measuredCostUSD: costUSD, measuredAPIDurationMs: apiDurationMs,
                           toolCalls: toolUseIDs.count, maxContextTokens: maxContext)
    }
}
