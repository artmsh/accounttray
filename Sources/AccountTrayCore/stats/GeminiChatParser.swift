import Foundation

/// Turns one Gemini CLI chat log (`~/.gemini/tmp/<project>/chats/session-*.jsonl`) into a
/// `SessionStat`.
///
/// Shape: a header line with `sessionId`/`startTime`, then one record per message. `gemini`
/// records carry `tokens: {input, output, cached, thoughts, tool, total}` where
/// `total == input + output + thoughts + tool` and `cached ⊆ input`. A record is written
/// twice when tool calls are attached to it (same `id`), so tokens are de-duplicated by
/// record id and tool calls by their own call id.
public enum GeminiChatParser {
    private static let tokensNeedle = Array("\"tokens\"".utf8)
    private static let sessionNeedle = Array("\"sessionId\"".utf8)
    private static let toolNeedle = Array("\"toolCalls\"".utf8)

    public static func parse(fileURL: URL) throws -> SessionStat? {
        var sessionID: String?
        var first: Date?
        var last: Date?
        var tokens = TokenTotals()
        var byModel: [String: TokenTotals] = [:]
        var seenIDs = Set<String>()
        var toolCallIDs = Set<String>()
        var maxContext: Int64 = 0

        try JSONLReader(url: fileURL).forEachLine { line in
            if let ts = JSONLScan.timestamp(line) {
                if first == nil || ts < first! { first = ts }
                if last == nil || ts > last! { last = ts }
            }
            let hasTokens = JSONLScan.contains(line, tokensNeedle)
            let hasSession = JSONLScan.contains(line, sessionNeedle)
            let hasTools = JSONLScan.contains(line, toolNeedle)
            guard hasTokens || hasSession || hasTools else { return }
            guard let obj = JSONLScan.object(line) else { return }

            if let sid = obj["sessionId"] as? String { sessionID = sid }
            if let startTime = obj["startTime"] as? String, let d = DateParse.iso(startTime) {
                first = min(first ?? d, d)
            }
            if let calls = obj["toolCalls"] as? [[String: Any]] {
                for c in calls {
                    if let id = c["id"] as? String { toolCallIDs.insert(id) }
                }
            }
            guard let usage = obj["tokens"] as? [String: Any] else { return }
            if let id = obj["id"] as? String, !seenIDs.insert(id).inserted { return }
            let cached = JSONLScan.int(usage["cached"])
            let input = JSONLScan.int(usage["input"])
            // Thinking and tool tokens are billed as output.
            let t = TokenTotals(input: max(0, input - cached),
                                output: JSONLScan.int(usage["output"])
                                    + JSONLScan.int(usage["thoughts"]) + JSONLScan.int(usage["tool"]),
                                cacheRead: cached,
                                reasoning: JSONLScan.int(usage["thoughts"]))
            tokens += t
            byModel[(obj["model"] as? String) ?? "unknown", default: TokenTotals()] += t
            maxContext = max(maxContext, input)
        }

        guard let start = first, tokens.total > 0 || !toolCallIDs.isEmpty else { return nil }
        let id = sessionID ?? fileURL.deletingPathExtension().lastPathComponent
        return SessionStat(cli: .geminiCLI, id: id, isSubagent: false,
                           start: start, end: last ?? start, tokens: tokens, byModel: byModel,
                           toolCalls: toolCallIDs.count, maxContextTokens: maxContext)
    }
}
