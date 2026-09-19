import Foundation

public struct AlertMetric: Sendable, Equatable {
    public let provider: ProviderID
    public let poolKey: String
    public let displayLabel: String
    public let metricId: String
    public let metricName: String

    public enum Kind: Sendable, Equatable {
        case usedPercent(Double, resetAt: Date?)        // 0–100
        case remainingFraction(Double, resetAt: Date?)  // 0–1
        case balance(Decimal)
        /// Spend against a hard billing cap (OpenAI's enforced `spend_limit`, OpenRouter's monthly
        /// key cap). Its own ladder, not the window one: crossing the cap stops the key until the
        /// period rolls over or the cap is raised. `cap` is always > 0.
        case spendOfCap(spent: Double, cap: Double, currency: String?)
    }
    public let kind: Kind

    public init(
        provider: ProviderID, poolKey: String, displayLabel: String,
        metricId: String, metricName: String, kind: Kind
    ) {
        self.provider = provider; self.poolKey = poolKey
        self.displayLabel = displayLabel; self.metricId = metricId
        self.metricName = metricName; self.kind = kind
    }
}

public enum AlertSeverity: String, Codable, Sendable, Equatable {
    case warning, critical, recovered
}

public struct AlertEvent: Sendable {
    public let metric: AlertMetric
    public let severity: AlertSeverity

    public init(metric: AlertMetric, severity: AlertSeverity) {
        self.metric = metric; self.severity = severity
    }
}
