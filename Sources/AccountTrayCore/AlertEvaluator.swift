import Foundation

public enum MetricLevel: String, Codable, Sendable, Equatable {
    case healthy, warned, critical
}

public typealias AlertState = [String: MetricLevel]

extension AlertState {
    func key(for m: AlertMetric) -> String {
        "\(Self.accountPrefix(provider: m.provider, poolKey: m.poolKey))\(m.metricId)"
    }
    /// Every key of one account starts with this; the trailing NUL keeps `a@x` from matching `a@xy`.
    static func accountPrefix(provider: ProviderID, poolKey: String) -> String {
        "\(provider.rawValue)\u{0}\(poolKey)\u{0}"
    }
    func level(for m: AlertMetric) -> MetricLevel { self[key(for: m)] ?? .healthy }
    mutating func setLevel(_ lv: MetricLevel, for m: AlertMetric) { self[key(for: m)] = lv }
}

public struct AlertEvaluator: Sendable {
    public init() {}

    /// `retaining` names accounts whose fetch failed this pass: their keys are carried over
    /// untouched, since a failed fetch says nothing about the quota — pruning them would drop a
    /// critical back to the implicit healthy and re-notify on the next good read. Every other key
    /// not seen this pass (a metric the account stopped reporting, an account no longer configured)
    /// is pruned.
    public func evaluate(
        _ metrics: [AlertMetric], state: AlertState, retaining: [Account] = []
    ) -> (state: AlertState, events: [AlertEvent]) {
        var next = state
        var events: [AlertEvent] = []
        var seen = Set<String>()

        for m in metrics {
            seen.insert(next.key(for: m))
            let prior = next.level(for: m)
            let (lv, ev) = transition(m: m, prior: prior)
            next.setLevel(lv, for: m)
            if let e = ev { events.append(e) }
        }

        let kept = retaining.map { AlertState.accountPrefix(provider: $0.provider, poolKey: $0.poolKey) }
        let stale = next.keys.filter { k in !seen.contains(k) && !kept.contains { k.hasPrefix($0) } }
        for k in stale { next.removeValue(forKey: k) }
        return (next, events)
    }

    private func targetLevel(kind: AlertMetric.Kind, prior: MetricLevel) -> MetricLevel {
        switch kind {
        case .usedPercent(let pct, _):
            if pct >= 90 { return .critical }
            if pct >= 70 { return prior == .critical ? .critical : .warned }
            if pct <= 10 { return .healthy }
            return prior

        case .remainingFraction(let frac, _):
            if frac <= 0.10 { return .critical }
            if frac <= 0.30 { return prior == .critical ? .critical : .warned }
            if frac >= 0.90 { return .healthy }
            return prior

        case .balance(let bal):
            return bal <= 0 ? .critical : .healthy

        case .spendOfCap(let spent, let cap, _):
            // Spend only climbs within a period, so the recovery floor sits well below the warning
            // line: it clears on the period's rollover (or a much larger cap), not on noise.
            let frac = spent / cap
            if frac >= 0.95 { return .critical }
            if frac >= 0.80 { return prior == .critical ? .critical : .warned }
            if frac <= 0.50 { return .healthy }
            return prior
        }
    }

    private func transition(m: AlertMetric, prior: MetricLevel) -> (MetricLevel, AlertEvent?) {
        let next = targetLevel(kind: m.kind, prior: prior)
        switch (prior, next) {
        case (.healthy, .warned):    return (.warned,   AlertEvent(metric: m, severity: .warning))
        case (.healthy, .critical):  return (.critical, AlertEvent(metric: m, severity: .critical))
        case (.warned,  .critical):  return (.critical, AlertEvent(metric: m, severity: .critical))
        case (.warned,  .healthy),
             (.critical, .healthy):  return (.healthy,  AlertEvent(metric: m, severity: .recovered))
        default:                     return (next, nil)
        }
    }
}
