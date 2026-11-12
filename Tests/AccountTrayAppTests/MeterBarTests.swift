import XCTest
import SwiftUI
import AccountTrayCore
@testable import AccountTray

@MainActor
final class MeterBarTests: XCTestCase {
    /// Renders the popover meter for eyeballing. The popover is `.transient`, so a synthetic click
    /// meant to expand a row dismisses it as often as not — rendering the view straight to a PNG is
    /// the only repeatable look at the detail meters.
    /// Off by default — set `METER_OUT` to a directory.
    func testWriteMeterSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["METER_OUT"] else {
            throw XCTSkip("set METER_OUT=<dir> to render the meter sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let cases: [(String, Double, Double?)] = [
            ("under-pace", 0.13, 0.37), ("on-pace", 0.40, 0.40),
            ("over-pace", 0.55, 0.30), ("exhausted", 0.98, 0.50), ("no-pace", 0.65, nil),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let sheet = VStack(alignment: .leading, spacing: 10) {
                ForEach(cases, id: \.0) { name, used, pace in
                    HStack(spacing: 9) {
                        MeterBar(fill: used, color: Tray.status(remaining: 1 - used, scheme),
                                 pace: pace, height: 6)
                            .frame(width: 190)
                        Text("\(Int(used * 100))%")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Tray.status(remaining: 1 - used, scheme))
                    }
                }
            }
            .padding(12)
            .background(scheme == .dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xF2F2F4))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let img = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("meters-\(scheme == .dark ? "dark" : "light").png"))
        }
    }

    /// Same idea for the detail footer's extra-usage line: the popover is transient, and the state
    /// worth looking at (enabled, nothing spent yet) is one no live account is reliably in.
    /// Off by default — set `METER_OUT` to a directory.
    func testWriteExtraUsageFooterSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["METER_OUT"] else {
            throw XCTSkip("set METER_OUT=<dir> to render the extra-usage footer sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let windows = [Window(label: "5-hour", usedPercent: 32, resetsAt: nil),
                       Window(label: "weekly", usedPercent: 61, resetsAt: nil)]
        func enabled(_ used: Double?, _ limit: Double?) -> ExtraUsage {
            ExtraUsage(isEnabled: true, usedCredits: used, monthlyLimit: limit, currency: "USD")
        }
        // The footer renders under every `RowVM.Kind`, so the widest line (spend + limit) is shown
        // against the balance and bucket layouts too — those are where the actions have the least
        // room left.
        let cases: [(String, UsageReport)] = [
            ("disabled", UsageReport(plan: "Max", windows: windows,
                                     extra: ExtraUsage(isEnabled: false, usedCredits: 3.2,
                                                       monthlyLimit: 50, currency: "USD"))),
            ("enabled-zero-spend", UsageReport(plan: "Max", windows: windows, extra: enabled(0, 50))),
            ("enabled-with-limit", UsageReport(plan: "Max", windows: windows, extra: enabled(3.2, 50))),
            ("enabled-near-limit", UsageReport(plan: "Max", windows: windows, extra: enabled(47.5, 50))),
            ("enabled-no-limit", UsageReport(plan: "Max", windows: windows, extra: enabled(3.2, nil))),
            // Four digits either side is where the line used to wrap and orphan the "/". Grouping
            // makes it longer still, so this is the state that has to stay on one row.
            ("enabled-four-digit", UsageReport(plan: "Max", windows: windows,
                                               extra: enabled(1234.56, 5000))),
            ("balance+limit", UsageReport(plan: "Pay as you go", extra: enabled(3.2, 50),
                                          balance: [BalanceLine(currency: "USD", total: 12.4,
                                                                granted: 10, toppedUp: 2.4)])),
            ("buckets+limit", UsageReport(
                plan: "Free", buckets: [Bucket(model: "gemini-2.5-pro", remainingFraction: 0.42,
                                               resetsAt: nil, tokenType: nil)],
                extra: enabled(3.2, 50),
                staticLimits: [StaticLimit(model: "project-wide", rpm: 60, rpd: 1_000)])),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let sheet = VStack(alignment: .leading, spacing: 8) {
                ForEach(cases, id: \.0) { name, report in
                    Text(name).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tokens(scheme).text2)
                    AccountDetail(vm: RowVM(
                        account: Account(provider: .claude, email: "a@example.com"),
                        result: .success(report)))
                        .frame(width: Tray.popWidth)
                }
            }
            .padding(12)
            .background(scheme == .dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xF2F2F4))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let img = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("extra-\(scheme == .dark ? "dark" : "light").png"))
        }
    }

    /// The API-key row states, collapsed and expanded, in both appearances: metered spend, spend
    /// against a key cap, a balance, and the "this key is not entitled to that reading" line —
    /// which must read as the quietest thing in the popover, not as the amber failure row.
    /// Off by default — set `METER_OUT` to a directory.
    func testWriteAPIKeyRowSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["METER_OUT"] else {
            throw XCTSkip("set METER_OUT=<dir> to render the API-key row sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func spend(_ used: Double, _ limit: Double?, _ label: String) -> ExtraUsage {
            ExtraUsage(isEnabled: true, usedCredits: used, monthlyLimit: limit,
                       currency: "USD", label: label)
        }
        let cases: [(String, ProviderID, UsageReport)] = [
            ("anthropic-plain-key", .anthropicAPI,
             UsageReport(unavailable: [UsageUnavailable(.usage, .requiresAdminKey)])),
            ("anthropic-admin-key", .anthropicAPI,
             UsageReport(extra: spend(20, nil, "Spend · month"))),
            ("openai-admin-key", .openaiAPI,
             UsageReport(extra: spend(12.4, 100, "Spend · month"))),
            ("openrouter-inference-key", .openrouter,
             UsageReport(extra: spend(12.5, 50, "Spend · month"),
                         unavailable: [UsageUnavailable(.balance, .requiresManagementKey)])),
            ("openrouter-management-key", .openrouter,
             UsageReport(plan: "management key",
                         balance: [BalanceLine(currency: "USD", total: 59.25, granted: 0, toppedUp: 100.5)])),
            ("vercel-ai-gateway", .vercelAIGateway,
             UsageReport(extra: spend(4.5, nil, "Spend · total"),
                         balance: [BalanceLine(currency: "USD", total: 95.5, granted: 0, toppedUp: 0)])),
            // Four digits either side, with a balance above: the widest the dedicated spend row and
            // the collapsed monospaced line ever get. Grouping the thousands made both longer.
            ("four-digit-spend-and-balance", .openaiAPI,
             UsageReport(extra: spend(1234.56, 5000, "Spend · month"),
                         balance: [BalanceLine(currency: "USD", total: 12_345.67, granted: 0, toppedUp: 0)])),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let sheet = VStack(alignment: .leading, spacing: 8) {
                ForEach(cases, id: \.0) { name, provider, report in
                    Text(name).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tokens(scheme).text2)
                    let account = Account(provider: provider, email: "work")
                    CompactAccountRow(
                        account: account,
                        vm: RowVM(account: account, result: .success(report)),
                        isActive: false, canSwitch: false, isLast: true, expanded: true)
                        .frame(width: Tray.popWidth)
                }
            }
            .padding(12)
            .background(scheme == .dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xF2F2F4))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let img = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("apikey-rows-\(scheme == .dark ? "dark" : "light").png"))
        }
    }

    /// The windowed rows whose shape depends on data no live account is in on demand: a Free plan's
    /// monthly-only window weeks from reset, Claude's three weekly windows, and a Codex account
    /// holding banked resets (the chip beside the clock, the detail line) — with an "Active" pill
    /// and the widest countdown, where the collapsed line has the least room.
    /// Off by default — set `METER_OUT` to a directory.
    func testWriteWindowedRowSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["METER_OUT"] else {
            throw XCTSkip("set METER_OUT=<dir> to render the windowed row sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let now = Date()
        let cases: [(String, ProviderID, UsageReport)] = [
            ("free-monthly-only", .codex,
             UsageReport(plan: "Free", windows: [Window(label: "30d", usedPercent: 100,
                                                        resetsAt: now.addingTimeInterval(704 * 3600))])),
            ("claude-weekly-scoped", .claude,
             UsageReport(plan: "Max", windows: [
                Window(label: "5h", usedPercent: 12, resetsAt: now.addingTimeInterval(3 * 3600)),
                Window(label: "7d", usedPercent: 64, resetsAt: now.addingTimeInterval(4 * 86400)),
                Window(label: "7d Sonnet", usedPercent: 20, resetsAt: now.addingTimeInterval(4 * 86400)),
                Window(label: "7d Opus", usedPercent: 100, resetsAt: now.addingTimeInterval(4 * 86400))])),
            ("codex-banked-resets", .codex,
             UsageReport(plan: "Plus", windows: [
                Window(label: "5h", usedPercent: 100, resetsAt: now.addingTimeInterval(4 * 3600 + 59 * 60)),
                Window(label: "7d", usedPercent: 100, resetsAt: now.addingTimeInterval(6 * 86400 + 23 * 3600))],
                         limitReached: true,
                         resetCredits: ResetCredits(count: 12, nextExpiry: now.addingTimeInterval(19 * 86400)))),
            ("antigravity-two-session-pools", .gemini,
             UsageReport(plan: "Starter Quota", windows: [
                Window(label: "5h Gemini", usedPercent: 0, resetsAt: now.addingTimeInterval(5 * 3600)),
                Window(label: "5h Claude + GPT", usedPercent: 0, resetsAt: now.addingTimeInterval(5 * 3600))])),
            ("antigravity-exhausted-session-pools", .gemini,
             UsageReport(plan: "Starter Quota", windows: [
                Window(label: "5h Gemini", usedPercent: 100, resetsAt: now.addingTimeInterval(5 * 3600)),
                Window(label: "5h Claude + GPT", usedPercent: 100, resetsAt: now.addingTimeInterval(5 * 3600))])),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let sheet = VStack(alignment: .leading, spacing: 8) {
                ForEach(cases, id: \.0) { name, provider, report in
                    Text(name).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tokens(scheme).text2)
                    let account = Account(provider: provider, email: "someone.long@example.com")
                    CompactAccountRow(
                        account: account,
                        vm: RowVM(account: account, result: .success(report), now: now),
                        isActive: true, canSwitch: true, isLast: true, expanded: true)
                        .frame(width: Tray.popWidth)
                }
            }
            .padding(12)
            .background(scheme == .dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xF2F2F4))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let img = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("windowed-rows-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}
