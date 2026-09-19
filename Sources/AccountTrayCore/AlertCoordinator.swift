import Foundation

public final class AlertCoordinator: Sendable {
    private let evaluator = AlertEvaluator()
    private let store: AlertStateStore
    public let delivery: any NotificationDelivery

    public init(store: AlertStateStore = AlertStateStore(), delivery: any NotificationDelivery) {
        self.store = store; self.delivery = delivery
    }

    public func process(
        results: [Account: Result<UsageReport, Error>],
        alertsEnabled: Bool
    ) async {
        let metrics: [AlertMetric] = results.flatMap { acc, res -> [AlertMetric] in
            guard case .success(let report) = res else { return [] }
            return normalize(report: report, account: acc)
        }

        let failed = results.compactMap { acc, res -> Account? in
            if case .failure = res { return acc }
            return nil
        }

        let state = store.load()
        let (newState, events) = evaluator.evaluate(metrics, state: state, retaining: failed)
        store.save(newState)

        guard alertsEnabled, !events.isEmpty else { return }

        let groups = group(events: events)
        let hasSevere = groups.contains { $0.severity != .recovered }
        let auth = await delivery.authorizationStatus()

        if auth == .denied { return }
        if auth == .notRequested {
            guard hasSevere else { return }
            guard await delivery.requestAuthorization() else { return }
        }

        for g in groups { await delivery.post(title: g.title, body: g.body) }
    }

    // MARK: - Normalize

    func normalize(report: UsageReport, account: Account) -> [AlertMetric] {
        let label = account.label ?? account.email
        switch account.provider {
        case .claude, .codex:
            return report.windows.map { w in
                AlertMetric(
                    provider: account.provider, poolKey: account.poolKey, displayLabel: label,
                    metricId: w.label, metricName: w.label,
                    kind: .usedPercent(w.usedPercent, resetAt: w.resetsAt)
                )
            }
        case .gemini:
            return report.buckets.compactMap { b -> AlertMetric? in
                guard let rem = b.remainingFraction else { return nil }
                return AlertMetric(
                    provider: .gemini, poolKey: account.poolKey, displayLabel: label,
                    metricId: b.model, metricName: b.model,
                    kind: .remainingFraction(rem, resetAt: b.resetsAt)
                )
            }
        case .deepseek:
            return report.balance.map { bl in
                AlertMetric(
                    provider: .deepseek, poolKey: account.poolKey, displayLabel: label,
                    metricId: bl.currency, metricName: bl.currency,
                    kind: .balance(bl.total)
                )
            }
        case .openaiAPI, .openrouter:
            // Only a hard spend cap alerts, on its own ladder (see `AlertMetric.Kind.spendOfCap`).
            // The report carries one only when it is real: OpenAI's `spend_limit` when enforcing,
            // OpenRouter's key cap when it refills monthly. Everything else here stays silent, the
            // balance included — see the arm below.
            guard let e = report.extra, e.isEnabled,
                  let cap = e.monthlyLimit, cap > 0, let spent = e.usedCredits
            else { return [] }
            return [AlertMetric(
                provider: account.provider, poolKey: account.poolKey, displayLabel: label,
                // A fixed id, never `e.label`: OpenRouter's caption changes with the cap, and the
                // id is the persisted state key.
                metricId: "spend-cap", metricName: "Monthly spend cap",
                kind: .spendOfCap(spent: spent, cap: cap, currency: e.currency)
            )]
        case .anthropicAPI, .vercelAIGateway:
            // Deliberately silent: neither report carries a cap (Anthropic's is month-to-date spend
            // alone, Vercel's a lifetime total and a balance). And no API-key balance may fall into
            // DeepSeek's balance-hits-zero policy, where it does not hold: a $0 OpenRouter or Vercel
            // balance is not an outage (BYOK and free models keep working; a Vercel team falls
            // through to its billing method), so a brand-new or deliberately-empty account would
            // fire a *critical* on its first refresh and, since a permanent zero never recovers,
            // never clear.
            return []
        }
    }

    // MARK: - Group + format

    struct NotifGroup {
        let title: String
        let body: String
        let severity: AlertSeverity
    }

    func group(events: [AlertEvent]) -> [NotifGroup] {
        var buckets: [String: [AlertEvent]] = [:]
        for e in events {
            let k = "\(e.metric.poolKey)\u{0}\(e.severity.rawValue)"
            buckets[k, default: []].append(e)
        }
        return buckets.values.compactMap(makeGroup).sorted { $0.title < $1.title }
    }

    private func makeGroup(_ events: [AlertEvent]) -> NotifGroup? {
        guard let first = events.first else { return nil }
        let prov = first.metric.provider
        let label = first.metric.displayLabel
        let title = "\(providerName(prov)) · \(label)"
        let sorted = events.map { $0.metric.metricName }.sorted()
        let resetAt = commonResetAt(events: events)

        let body: String
        switch first.severity {
        case .warning:   body = warningBody(events, sorted, prov, resetAt)
        case .critical:  body = criticalBody(events, sorted, prov)
        case .recovered: body = recoveryBody(events, sorted, prov)
        }
        return NotifGroup(title: title, body: body, severity: first.severity)
    }

    private func warningBody(
        _ events: [AlertEvent], _ sorted: [String], _ prov: ProviderID, _ resetAt: Date?
    ) -> String {
        switch prov {
        case .claude, .codex:
            let pct = events.compactMap { usedPct($0.metric.kind) }.max() ?? 0
            let names = sorted.joined(separator: ", ")
            let suffix = resetAt.map { ", resets in \(relativeTime($0))" } ?? ""
            return "\(names) at \(Int(pct.rounded()))%\(suffix)"
        case .gemini:
            if events.count == 1 {
                let rem = remainingFrac(events[0].metric.kind) ?? 0
                let pct = Int((rem * 100).rounded())
                let suffix = resetAt.map { ", resets in \(relativeTime($0))" } ?? ""
                return "\(sorted[0]) at \(pct)% remaining\(suffix)"
            }
            let worst = events.compactMap { remainingFrac($0.metric.kind) }.min() ?? 0
            return "\(events.count) model quotas at \(Int((worst * 100).rounded()))% remaining or less"
        case .deepseek:
            return sorted.joined(separator: ", ")
        case .anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway:
            return spendCapBody(events, sorted, verb: "at")
        }
    }

    private func criticalBody(
        _ events: [AlertEvent], _ sorted: [String], _ prov: ProviderID
    ) -> String {
        switch prov {
        case .claude, .codex:
            let pct = events.compactMap { usedPct($0.metric.kind) }.max() ?? 0
            return "\(sorted.joined(separator: ", ")) critical at \(Int(pct.rounded()))%"
        case .gemini:
            if events.count == 1 {
                let rem = remainingFrac(events[0].metric.kind) ?? 0
                return "\(sorted[0]) critical at \(Int((rem * 100).rounded()))% remaining"
            }
            return "\(events.count) model quotas critical"
        case .deepseek:
            if events.count == 1 { return "\(sorted[0]) balance depleted" }
            return sorted.joined(separator: ", ") + " — balance depleted"
        case .anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway:
            return spendCapBody(events, sorted, verb: "critical at")
        }
    }

    private func recoveryBody(
        _ events: [AlertEvent], _ sorted: [String], _ prov: ProviderID
    ) -> String {
        switch prov {
        case .claude, .codex:
            return "\(sorted.joined(separator: ", ")) reset"
        case .gemini:
            if events.count == 1 { return "\(sorted[0]) quota recovered" }
            return "\(events.count) model quotas recovered"
        case .deepseek:
            if events.count == 1 { return "\(sorted[0]) balance restored" }
            return sorted.joined(separator: ", ") + " — balance restored"
        case .anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway:
            return spendCapBody(events, sorted, verb: "back to")
        }
    }

    /// "Monthly spend cap at 82% — $82.00 of $100.00". `normalize` emits at most one cap metric
    /// per account, so a group is a single event.
    private func spendCapBody(_ events: [AlertEvent], _ sorted: [String], verb: String) -> String {
        guard events.count == 1, case .spendOfCap(let spent, let cap, let cur) = events[0].metric.kind
        else { return sorted.joined(separator: ", ") }
        let pct = Int((spent / cap * 100).rounded())
        return "\(sorted[0]) \(verb) \(pct)% — \(Self.money(spent, cur)) of \(Self.money(cap, cur))"
    }

    // MARK: - Helpers

    private func commonResetAt(events: [AlertEvent]) -> Date? {
        let dates = events.compactMap { resetDate($0.metric.kind) }
        guard let first = dates.first else { return nil }
        return dates.dropFirst().allSatisfy { $0 == first } ? first : nil
    }

    private func resetDate(_ kind: AlertMetric.Kind) -> Date? {
        switch kind {
        case .usedPercent(_, let d): return d
        case .remainingFraction(_, let d): return d
        case .balance, .spendOfCap: return nil
        }
    }

    private func usedPct(_ kind: AlertMetric.Kind) -> Double? {
        if case .usedPercent(let v, _) = kind { return v }
        return nil
    }

    private func remainingFrac(_ kind: AlertMetric.Kind) -> Double? {
        if case .remainingFraction(let v, _) = kind { return v }
        return nil
    }

    private func providerName(_ p: ProviderID) -> String {
        switch p {
        case .claude:   return "Claude Code"
        case .codex:    return "Codex"
        case .gemini:   return "Antigravity"
        case .deepseek: return "DeepSeek"
        case .anthropicAPI: return "Anthropic API"
        case .openaiAPI: return "OpenAI API"
        case .openrouter: return "OpenRouter"
        case .vercelAIGateway: return "Vercel AI Gateway"
        }
    }

    private static let moneyFmt: NumberFormatter = {
        // Pinned like the app's `Tray.money`: a notification should not read "$1,234.56" on one
        // machine and "1 234,56 $" on another.
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.decimalSeparator = "."
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.roundingMode = .halfUp
        return f
    }()

    static func money(_ v: Double, _ currency: String?) -> String {
        let n = moneyFmt.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
        switch (currency ?? "USD").uppercased() {
        case "USD": return "$" + n
        case "EUR": return "€" + n
        case "GBP": return "£" + n
        default:    return "\(n) \(currency ?? "")"
        }
    }

    private func relativeTime(_ date: Date) -> String { Self.relativeTime(date) }

    /// "29d 8h" / "2d" past a day — a monthly window's reset is weeks out, and "704h" is not a
    /// number anyone reads — else "3h 5m" / "3h" / "5m".
    static func relativeTime(_ date: Date, now: Date = Date()) -> String {
        let secs = max(0, date.timeIntervalSince(now))
        let total = Int(secs)
        let d = total / 86400
        if d > 0 {
            let dh = (total % 86400) / 3600
            return dh > 0 ? "\(d)d \(dh)h" : "\(d)d"
        }
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 && m > 0 { return "\(h)h \(m)m" }
        if h > 0 { return "\(h)h" }
        return "\(max(m, 1))m"
    }
}
