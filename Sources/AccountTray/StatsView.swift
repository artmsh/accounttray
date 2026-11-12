import SwiftUI
import AccountTrayCore

// Global usage window: everything the local agent-CLI logs can tell us about what has been
// spent — tokens, API-equivalent money, model time, and per-session shape.
//
// Design follows DESIGN.md as expressed in the existing tray token system: one accent colour
// for interaction, near-black/parchment surfaces, hairlines instead of shadows, and display
// numerals with negative tracking. Chrome recedes; the numbers are the product.

struct StatsView: View {
    @ObservedObject var model: StatsModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)
        VStack(spacing: 0) {
            header(t)
            Rectangle().fill(t.hair).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let s = model.summary {
                        hero(s, t)
                        sectionLabel("BY AGENT CLI")
                        if s.perCLI.isEmpty {
                            Text(s.range == .all ? "No sessions logged."
                                                 : "No sessions started in this range.")
                                .font(.system(size: 11)).foregroundStyle(t.text3)
                                .padding(.horizontal, 16).padding(.bottom, 8)
                        }
                        ForEach(Array(s.perCLI.enumerated()), id: \.offset) { _, c in
                            cliCard(c, t)
                        }
                        footnotes(s, t)
                    } else {
                        placeholder(t)
                    }
                }
                .padding(.bottom, 18)
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .background(t.bg)
        .background(.ultraThinMaterial)
        .onAppear { model.loadIfNeeded() }
    }

    // MARK: - Header

    private func header(_ t: Tokens) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.bar").font(.system(size: 14)).foregroundStyle(t.text2)
            Text("Usage")
                .font(.system(size: 13, weight: .semibold)).tracking(-0.2)
                .foregroundStyle(t.text)
            // A bounded range names its own span in the picker; only the lifetime view needs to
            // say where the logs begin.
            if model.range == .all, let since = model.summary?.since {
                Text("since \(Fmt.day(since))")
                    .font(.system(size: 11)).foregroundStyle(t.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Picker("Range", selection: Binding(get: { model.range }, set: { model.select($0) })) {
                ForEach(UsageStatsRange.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("statsRangePicker")
            if case .scanning(let p) = model.state {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 12, height: 12)
                    // Numbers already on screen are the last scan's: say they are being
                    // refreshed, quietly, rather than count files over them.
                    Text(model.isUpdating ? "Updating…" : scanLabel(p))
                        .font(.system(size: 11)).foregroundStyle(t.text3)
                        .monospacedDigit().lineLimit(1)
                }
            } else {
                Button { model.refresh() } label: {
                    Text("Rescan").font(.system(size: 12, weight: .medium)).foregroundStyle(t.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("statsRescanButton")
            }
        }
        .padding(.init(top: 10, leading: 16, bottom: 10, trailing: 16))
    }

    private func scanLabel(_ p: UsageStatsScanner.Progress?) -> String {
        guard let p, p.total > 0 else { return "Scanning logs…" }
        return "\(p.scanned)/\(p.total)"
    }

    // MARK: - Hero numbers

    private func hero(_ s: UsageStatsSummary, _ t: Tokens) -> some View {
        let total = s.total
        return HStack(spacing: 10) {
            heroTile(t, "TOKENS", Fmt.tokens(total.tokens.total),
                     "\(Fmt.tokens(total.tokens.input + total.tokens.cacheRead + total.tokens.cacheWrite)) prompt · \(Fmt.tokens(total.tokens.output)) output")
            heroTile(t, "COST", Fmt.money(total.costUSD),
                     total.unpricedSessions > 0
                        ? "API-equivalent · \(Tray.grouped(total.unpricedSessions)) \(total.unpricedSessions == 1 ? "run" : "runs") unpriced"
                        : "API-equivalent")
            heroTile(t, "MODEL TIME", Fmt.duration(Double(total.apiDurationMs) / 1000),
                     total.apiDurationCoverage > 0
                        ? "measured on \(Fmt.percent(total.apiDurationCoverage)) of runs"
                        : "not recorded by these CLIs")
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    private func heroTile(_ t: Tokens, _ label: String, _ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold)).tracking(0.8)
                .foregroundStyle(t.text3)
            Text(value)
                .font(.system(size: 27, weight: .semibold)).tracking(-0.6)
                .monospacedDigit()
                .foregroundStyle(t.text)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(caption)
                .font(.system(size: 10.5)).foregroundStyle(t.text3)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.init(top: 12, leading: 14, bottom: 12, trailing: 12))
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(t.card))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(t.hairOut, lineWidth: 0.5))
    }

    // MARK: - Per-CLI

    private func cliCard(_ c: CLIStats, _ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let p = c.cli.map(Self.providerID) { ProviderChip(provider: p, size: 18, radius: 5) }
                Text(c.cli?.displayName ?? "All")
                    .font(.system(size: 12.5, weight: .semibold)).tracking(-0.2)
                    .foregroundStyle(t.text)
                Spacer(minLength: 8)
                Text(sessionsLabel(c))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(t.text2)
            }
            if c.hasUsageData {
                metricGrid(c, t)
            } else {
                Text("Sessions logged, but this CLI records no token usage.")
                    .font(.system(size: 11)).foregroundStyle(t.text3)
            }
        }
        .padding(.init(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(t.card))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(t.hairOut, lineWidth: 0.5))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func sessionsLabel(_ c: CLIStats) -> String {
        let sessions = "\(Tray.grouped(c.sessions)) \(c.sessions == 1 ? "session" : "sessions")"
        guard c.subagentSessions > 0 else { return sessions }
        return sessions + " · \(Tray.grouped(c.subagentSessions)) subagent \(c.subagentSessions == 1 ? "run" : "runs")"
    }

    private func metricGrid(_ c: CLIStats, _ t: Tokens) -> some View {
        let cost = c.unpricedSessions > 0 && c.costUSD == 0 ? "—" : Fmt.money(c.costUSD)
        let items: [(String, String, String?)] = [
            ("Tokens", Fmt.tokens(c.tokens.total),
             "\(Fmt.tokens(c.tokens.cacheRead)) cached read"),
            ("Cost", cost, c.unpricedSessions > 0
                ? "\(Tray.grouped(c.unpricedSessions)) unpriced \(c.unpricedSessions == 1 ? "run" : "runs")" : nil),
            ("Model time", c.apiDurationSessions > 0
                ? Fmt.duration(Double(c.apiDurationMs) / 1000) : "—",
             c.apiDurationSessions > 0 ? "\(Fmt.percent(c.apiDurationCoverage)) coverage" : "not logged"),
            ("Tools / session", String(format: "%.1f", c.avgToolCallsPerSession),
             "\(Tray.grouped(c.toolCalls)) calls"),
            ("Session length", Fmt.duration(c.medianDurationSec),
             "median · mean \(Fmt.duration(c.avgDurationSec))"),
            ("Context", Fmt.tokens(c.avgContextTokens), "avg peak prompt"),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .leading),
                                        count: 3), alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0)
                        .font(.system(size: 9.5, weight: .bold)).tracking(0.6)
                        .foregroundStyle(t.text3)
                    Text(item.1)
                        .font(.system(size: 14, weight: .semibold)).tracking(-0.3)
                        .monospacedDigit().foregroundStyle(t.text)
                    if let sub = item.2 {
                        Text(sub).font(.system(size: 10)).foregroundStyle(t.text3).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Footnotes

    private func footnotes(_ s: UsageStatsSummary, _ t: Tokens) -> some View {
        let unpriced = s.total.unpricedModels.sorted().prefix(6).joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 5) {
            note(t, "\(Tray.grouped(s.filesScanned)) session files scanned"
                 + (s.reparsedFiles > 0 ? " · \(Tray.grouped(s.reparsedFiles)) re-read" : " · cached"))
            if s.range != .all {
                note(t, "A session counts, whole, in the range it started in — one still running "
                     + "from yesterday is not in Today.")
            }
            if !unpriced.isEmpty {
                note(t, "No published rates for \(unpriced) — those tokens are counted but not costed. "
                     + "Add rates to ~/.config/account-tray/pricing.json to include them.")
            }
            note(t, "Claude Code logs subagent turns inside the parent transcript, so its "
                 + "sub-sessions are folded into the session counts; Codex records them "
                 + "separately. Runs include sessions and separately logged subagent runs; "
                 + "unpriced and model-time coverage counts include both.")
            note(t, "Cost is API-equivalent: what the tokens would bill at list price, not what a "
                 + "subscription charged. Model time counts only what a CLI recorded itself.")
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func note(_ t: Tokens, _ s: String) -> some View {
        Text(s)
            .font(.system(size: 10.5)).foregroundStyle(t.text3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionLabel(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 10, weight: .bold)).tracking(0.8)
            .foregroundStyle(Tokens(scheme).text3)
            .padding(.init(top: 18, leading: 16, bottom: 8, trailing: 16))
    }

    private func placeholder(_ t: Tokens) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 30)).foregroundStyle(t.text3)
            Text(model.isScanning ? "Reading agent session logs…" : "No agent session logs found")
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(t.text2)
            Text(model.isScanning
                 ? "The first pass reads every transcript; later ones are incremental."
                 : "Claude Code, Codex and Gemini CLI transcripts are read from your home directory.")
                .font(.system(size: 11)).foregroundStyle(t.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 70).padding(.horizontal, 30)
    }

    /// The stats CLIs map onto the same provider identities the rest of the app draws.
    private static func providerID(_ cli: AgentCLI) -> ProviderID {
        switch cli {
        case .claudeCode: return .claude
        case .codex:      return .codex
        case .antigravity:return .gemini
        case .geminiCLI:  return .gemini
        }
    }
}

// MARK: - Number formatting

enum Fmt {
    /// 1.2k / 34.5M / 9.96B — headline numbers stay one glance wide.
    static func tokens(_ n: Int64) -> String {
        let v = Double(n)
        switch abs(v) {
        case 1e12...:  return String(format: "%.2fT", v / 1e12)
        case 1e9...:   return String(format: "%.2fB", v / 1e9)
        case 1e6...:   return String(format: "%.1fM", v / 1e6)
        case 1e3...:   return String(format: "%.1fk", v / 1e3)
        default:       return Tray.grouped(Int(n))
        }
    }

    static func money(_ usd: Double) -> String {
        if usd >= 10_000 { return String(format: "$%.1fk", usd / 1000) }
        if usd >= 100 { return String(format: "$%.0f", usd) }
        return String(format: "$%.2f", usd)
    }

    /// 3d 4h / 5h 12m / 42m / 18s
    static func duration(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.rounded()))
        if s >= 86_400 { return "\(s / 86_400)d \((s % 86_400) / 3600)h" }
        if s >= 3600 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        if s >= 60 { return "\(s / 60)m" }
        return "\(s)s"
    }

    static func percent(_ f: Double) -> String { String(format: "%.0f%%", f * 100) }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMM d, yyyy"; return f
    }()
    /// "Mar 18, 2025" — a lifetime window spans years, so the year has to be there.
    static func day(_ date: Date) -> String { dayFmt.string(from: date) }
}
