import Foundation

/// USD per **million** tokens for one model.
public struct ModelRate: Sendable, Codable, Equatable {
    public var input: Double
    public var output: Double
    public var cacheRead: Double
    public var cacheWrite5m: Double
    public var cacheWrite1h: Double

    public init(input: Double, output: Double,
                cacheRead: Double? = nil, cacheWrite5m: Double? = nil, cacheWrite1h: Double? = nil) {
        self.input = input
        self.output = output
        // Anthropic's standard cache multipliers: read 0.1×, 5m write 1.25×, 1h write 2× of input.
        self.cacheRead = cacheRead ?? input * 0.1
        self.cacheWrite5m = cacheWrite5m ?? input * 1.25
        self.cacheWrite1h = cacheWrite1h ?? input * 2.0
    }

    public func cost(_ t: TokenTotals) -> Double {
        (Double(t.input) * input
            + Double(t.output) * output
            + Double(t.cacheRead) * cacheRead
            + Double(t.cacheWrite5m) * cacheWrite5m
            + Double(t.cacheWrite1h) * cacheWrite1h) / 1_000_000
    }
}

public struct SessionCost: Sendable, Equatable {
    public var usd: Double
    /// Models in the session that have no rate — their tokens are excluded from `usd`.
    public var unpricedModels: Set<String>
    /// True when the number came from the CLI's own accounting rather than our table.
    public var measured: Bool
}

/// Model → rate lookup with longest-prefix matching, plus a user-editable override file.
///
/// Only rates we can source are built in (Anthropic's published per-model prices, verified
/// against Claude Code's own `cost-state.costUSD` to the cent). OpenAI/Google model rates are
/// deliberately absent rather than guessed: their tokens are reported as *unpriced* until the
/// user drops rates into `~/.config/account-tray/pricing.json`:
///
///     { "gpt-5-codex": { "input": 1.25, "output": 10.0, "cacheRead": 0.125 } }
public struct PricingTable: Sendable {
    /// Prefix → rate. Longest matching prefix wins, so `claude-opus-5` and a dated
    /// `claude-opus-5-20260401` both resolve.
    private var rates: [String: ModelRate]

    public static let builtin: [String: ModelRate] = [
        "claude-fable-5":   ModelRate(input: 10, output: 50),
        "claude-mythos-5":  ModelRate(input: 10, output: 50),
        "claude-opus-5":    ModelRate(input: 5,  output: 25),
        "claude-opus-4-8":  ModelRate(input: 5,  output: 25),
        "claude-opus-4-7":  ModelRate(input: 5,  output: 25),
        "claude-opus-4-6":  ModelRate(input: 5,  output: 25),
        "claude-opus-4-5":  ModelRate(input: 5,  output: 25),
        "claude-sonnet-5":  ModelRate(input: 2,  output: 10),
        "claude-sonnet-4-6": ModelRate(input: 3, output: 15),
        "claude-sonnet-4-5": ModelRate(input: 3, output: 15),
        "claude-haiku-4-5": ModelRate(input: 1,  output: 5),
    ]

    public init(rates: [String: ModelRate] = PricingTable.builtin) { self.rates = rates }

    /// Built-ins plus (overriding) whatever the user put in `overridesURL`.
    public static func load(overridesURL: URL?) -> PricingTable {
        var rates = builtin
        if let url = overridesURL, let data = try? Data(contentsOf: url),
           let user = try? JSONDecoder().decode([String: ModelRate].self, from: data) {
            for (k, v) in user { rates[k] = v }
        }
        return PricingTable(rates: rates)
    }

    public func rate(for model: String) -> ModelRate? {
        var best: (String, ModelRate)?
        for (prefix, rate) in rates where model.hasPrefix(prefix) {
            if best == nil || prefix.count > best!.0.count { best = (prefix, rate) }
        }
        return best?.1
    }

    public func cost(for session: SessionStat) -> SessionCost {
        // The CLI's own total wins when present — it prices models we may not know and
        // reflects whatever discounts/tiers actually applied.
        if let measured = session.measuredCostUSD {
            return SessionCost(usd: measured, unpricedModels: [], measured: true)
        }
        var usd = 0.0
        var unpriced: Set<String> = []
        for (model, tokens) in session.byModel {
            if let r = rate(for: model) { usd += r.cost(tokens) }
            else if tokens.total > 0 { unpriced.insert(model) }
        }
        return SessionCost(usd: usd, unpricedModels: unpriced, measured: false)
    }
}

extension ModelRate {
    // Custom decoding so an override file may specify only `input`/`output` and inherit
    // the standard cache multipliers.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(input: try c.decode(Double.self, forKey: .input),
                  output: try c.decode(Double.self, forKey: .output),
                  cacheRead: try c.decodeIfPresent(Double.self, forKey: .cacheRead),
                  cacheWrite5m: try c.decodeIfPresent(Double.self, forKey: .cacheWrite5m),
                  cacheWrite1h: try c.decodeIfPresent(Double.self, forKey: .cacheWrite1h))
    }
}
