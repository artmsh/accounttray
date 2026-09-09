import Foundation

/// Turns one Codex rollout (`~/.codex/sessions/<y>/<m>/<d>/rollout-*.jsonl`) into a `SessionStat`.
///
/// Codex's token accounting is the mirror image of Claude's:
///
/// * `info.total_token_usage` is **cumulative** for the session and monotonic (verified across
///   full rollouts), so the last event is the session total — summing the events would
///   over-count by ~10%.
/// * The counts are **inclusive**: `cached_input_tokens ⊆ input_tokens`, and
///   `input + output == total`. We subtract the cached part so `TokenTotals` stays disjoint
///   and comparable with Claude's.
///
/// `cache_write_input_tokens` is reported but not added as a separate bucket: it is part of
/// `input_tokens` (adding it would break `input + output == total`) and is not separately
/// billed.
public enum CodexRolloutParser {
    private static let interestingNeedles: [[UInt8]] = [
        Array("token_count".utf8), Array("session_meta".utf8), Array("turn_context".utf8),
        Array("_call\"".utf8), Array("_call\" ".utf8),
    ]

    public static func parse(fileURL: URL) throws -> SessionStat? {
        var sessionID: String?
        var isSubagent = false
        var first: Date?
        var last: Date?
        var currentModel = "unknown"
        var byModel: [String: TokenTotals] = [:]
        var cumulative = TokenTotals()
        var cumulativeSeen = false
        var maxContext: Int64 = 0
        var toolCallIDs = Set<String>()
        var anonymousToolCalls = 0

        try JSONLReader(url: fileURL).forEachLine { line in
            if let ts = JSONLScan.timestamp(line) {
                if first == nil || ts < first! { first = ts }
                if last == nil || ts > last! { last = ts }
            }
            guard interestingNeedles.contains(where: { JSONLScan.contains(line, $0) }) else { return }
            guard let obj = JSONLScan.object(line),
                  let payload = obj["payload"] as? [String: Any] else { return }

            switch obj["type"] as? String {
            case "session_meta":
                sessionID = (payload["id"] as? String) ?? (payload["session_id"] as? String)
                // Subagent threads get their own rollout file; counting them as sessions would
                // inflate the session count and deflate every per-session average.
                let spawnedBySubagent = (payload["source"] as? [String: Any])?["subagent"] != nil
                isSubagent = (payload["thread_source"] as? String) == "subagent" || spawnedBySubagent
                if let m = payload["model"] as? String { currentModel = m }
            case "turn_context":
                if let m = payload["model"] as? String { currentModel = m }
            case "event_msg" where payload["type"] as? String == "token_count":
                guard let info = payload["info"] as? [String: Any],
                      let total = info["total_token_usage"] as? [String: Any] else { return }
                let running = normalise(total)
                // Attribute the delta since the previous snapshot to the model in force now,
                // so a session that switched models is priced per model.
                let delta = subtract(running, cumulative)
                if delta.total > 0 { byModel[currentModel, default: TokenTotals()] += delta }
                cumulative = running
                cumulativeSeen = true
                if let lastUse = info["last_token_usage"] as? [String: Any] {
                    // Prompt size actually sent, not `model_context_window` (the ceiling).
                    maxContext = max(maxContext, JSONLScan.int(lastUse["input_tokens"]))
                }
            case "response_item":
                let kind = payload["type"] as? String ?? ""
                guard kind.hasSuffix("_call"), kind != "custom_tool_call_output" else { return }
                if let id = payload["call_id"] as? String ?? payload["id"] as? String {
                    toolCallIDs.insert(id)
                } else {
                    anonymousToolCalls += 1
                }
            default:
                return
            }
        }

        guard cumulativeSeen, let start = first else { return nil }
        let id = sessionID ?? fileURL.deletingPathExtension().lastPathComponent
        return SessionStat(cli: .codex, id: id, isSubagent: isSubagent,
                           start: start, end: last ?? start, tokens: cumulative, byModel: byModel,
                           measuredCostUSD: nil, measuredAPIDurationMs: nil,
                           toolCalls: toolCallIDs.count + anonymousToolCalls,
                           maxContextTokens: maxContext)
    }

    /// Inclusive Codex counts → disjoint `TokenTotals`.
    private static func normalise(_ usage: [String: Any]) -> TokenTotals {
        let input = JSONLScan.int(usage["input_tokens"])
        let cached = JSONLScan.int(usage["cached_input_tokens"])
        return TokenTotals(input: max(0, input - cached),
                           output: JSONLScan.int(usage["output_tokens"]),
                           cacheRead: cached,
                           reasoning: JSONLScan.int(usage["reasoning_output_tokens"]))
    }

    /// Delta between two cumulative snapshots, floored at zero in case a rollout ever resets.
    private static func subtract(_ a: TokenTotals, _ b: TokenTotals) -> TokenTotals {
        TokenTotals(input: max(0, a.input - b.input), output: max(0, a.output - b.output),
                    cacheRead: max(0, a.cacheRead - b.cacheRead),
                    cacheWrite5m: max(0, a.cacheWrite5m - b.cacheWrite5m),
                    cacheWrite1h: max(0, a.cacheWrite1h - b.cacheWrite1h),
                    reasoning: max(0, a.reasoning - b.reasoning))
    }
}
