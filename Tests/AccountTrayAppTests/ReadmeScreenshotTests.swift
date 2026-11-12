import XCTest
import AppKit
import SwiftUI
import AccountTrayCore
@testable import AccountTray

/// Renders the README's `docs/screenshots/popover.png` and `states.png` from the real `MenuView`
/// over fixture accounts, so a refresh is one command and never shows a real address:
///
///     ACCOUNTTRAY_RENDER_SCREENSHOTS=$PWD/docs/screenshots swift test --filter ReadmeScreenshotTests
///
/// Skipped unless that variable names the output directory. The model sits on a `TestSandbox`
/// with an empty provider registry and is never started, so nothing is fetched and nothing under
/// the real `$HOME`, Keychain or defaults is read or written — the reports are set by hand.
@MainActor
final class ReadmeScreenshotTests: XCTestCase {
    private var outDir: URL!
    private let sandbox = TestSandbox()

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ACCOUNTTRAY_RENDER_SCREENSHOTS"],
              !dir.isEmpty else {
            throw XCTSkip("set ACCOUNTTRAY_RENDER_SCREENSHOTS=<dir> to render the README screenshots")
        }
        outDir = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    // MARK: fixtures

    private let workClaude = Account(provider: .claude, email: "work@studio.io")
    private let janeClaude = Account(provider: .claude, email: "jane@hey.com")
    private let workCodex = Account(provider: .codex, email: "work@studio.io")
    private let teamCodex = Account(provider: .codex, email: "team@studio.io")
    private let expiredCodex = Account(provider: .codex, email: "expired@studio.io")
    private let janeAG = Account(provider: .gemini, email: "jane@gmail.com")
    private let labAG = Account(provider: .gemini, email: "lab@gmail.com")
    private let deepseek = Account(provider: .deepseek, email: "api@studio.io")
    private let openrouter = Account(provider: .openrouter, email: "router@studio.io")

    private struct Expired: Error {}

    private func hours(_ h: Double, _ now: Date) -> Date { now.addingTimeInterval(h * 3600) }

    private func claudeMax(_ now: Date) -> UsageReport {
        UsageReport(plan: "Max 5x", windows: [
            Window(label: "5h", usedPercent: 78, resetsAt: hours(2.22, now)),
            Window(label: "7d", usedPercent: 41, resetsAt: hours(4 * 24 + 6, now)),
            Window(label: "7d Fable", usedPercent: 52, resetsAt: hours(4 * 24 + 6, now)),
        ], extra: ExtraUsage(isEnabled: true, usedCredits: 3.20, monthlyLimit: 50, currency: "USD"))
    }

    private func claudePro(_ now: Date) -> UsageReport {
        UsageReport(plan: "Pro", windows: [
            Window(label: "5h", usedPercent: 12, resetsAt: hours(4.95, now)),
            Window(label: "7d", usedPercent: 8, resetsAt: hours(6 * 24, now)),
        ])
    }

    private func codexPlus(_ now: Date) -> UsageReport {
        UsageReport(plan: "Plus", windows: [
            Window(label: "5h", usedPercent: 54, resetsAt: hours(1.02, now)),
            Window(label: "7d", usedPercent: 33, resetsAt: hours(3 * 24, now)),
        ], resetCredits: ResetCredits(count: 2, nextExpiry: hours(21 * 24, now)))
    }

    private func codexPro(_ now: Date) -> UsageReport {
        UsageReport(plan: "Pro", windows: [
            Window(label: "5h", usedPercent: 5, resetsAt: hours(4.67, now)),
            Window(label: "7d", usedPercent: 19, resetsAt: hours(5 * 24, now)),
        ])
    }

    /// Antigravity's merged pools, labelled the way `GeminiQuotaParser.parseQuotaSummary` does.
    private func antigravity(_ now: Date) -> UsageReport {
        UsageReport(plan: "Paid", windows: [
            Window(label: "5h Gemini", usedPercent: 22, resetsAt: hours(3.5, now)),
            Window(label: "7d Gemini", usedPercent: 31, resetsAt: hours(5 * 24, now)),
            Window(label: "5h Claude + GPT", usedPercent: 64, resetsAt: hours(1.4, now)),
            Window(label: "7d Claude + GPT", usedPercent: 47, resetsAt: hours(5 * 24, now)),
        ])
    }

    private func deepseekBalance() -> UsageReport {
        UsageReport(balance: [BalanceLine(currency: "USD", total: 18.42, granted: 0, toppedUp: 18.42)])
    }

    /// An inference key: works, but cannot read the balance — the quiet "unavailable" reading.
    private func openRouterKey() -> UsageReport {
        UsageReport(unavailable: [UsageUnavailable(.balance, .requiresManagementKey)])
    }

    private func model(accounts: [Account], reports: [Account: Result<UsageReport, Error>],
                       active: [ProviderID: String]) -> StatusModel {
        let m = sandbox.model()
        m.config.accounts = accounts
        m.reports = reports
        m.activeByProvider = active
        return m
    }

    // MARK: shots

    func testPopover() throws {
        let now = Date()
        let m = model(
            accounts: [workClaude, janeClaude, workCodex, teamCodex, expiredCodex],
            reports: [workClaude: .success(claudeMax(now)), janeClaude: .success(claudePro(now)),
                      workCodex: .success(codexPlus(now)), teamCodex: .success(codexPro(now)),
                      expiredCodex: .failure(Expired())],
            active: [.claude: workClaude.email, .codex: workCodex.email])
        m.expandedKey = workClaude.poolKey
        try write([snapshot(m)], to: "popover.png")
    }

    /// Two popovers side by side: the switch confirmation (and a reset toast) over the
    /// subscription list, and the other row states. The confirm card covers the middle of whatever it sits
    /// on, so the states cannot share a single popover with it and stay readable.
    func testStates() throws {
        let now = Date()
        let confirm = model(
            accounts: [workClaude, janeClaude, workCodex, teamCodex],
            reports: [workClaude: .success(claudeMax(now)), janeClaude: .success(claudePro(now)),
                      workCodex: .success(codexPlus(now)), teamCodex: .success(codexPro(now))],
            active: [.claude: workClaude.email, .codex: workCodex.email])
        confirm.expandedKey = workClaude.poolKey
        confirm.confirmTarget = janeClaude
        // Set directly rather than through `flash`, whose dismiss timer would race the capture.
        // It sits under the card, over the scrimmed bottom row.
        confirm.toast = .init(message: "Codex · work@studio.io — 5h reset, quota freed",
                              icon: "bell.fill", color: .blue)

        let states = model(
            accounts: [expiredCodex, janeAG, labAG, deepseek, openrouter],
            reports: [expiredCodex: .failure(Expired()),
                      janeAG: .success(antigravity(now)), deepseek: .success(deepseekBalance()),
                      openrouter: .success(openRouterKey())],
            active: [.gemini: janeAG.email])
        states.expandedKey = janeAG.poolKey

        try write([snapshot(confirm), snapshot(states)], to: "states.png")
        try write([snapshot(confirm, scheme: .light)], to: "switch-confirm-light.png")
        confirm.confirmTarget = nil
        confirm.signOutTarget = janeClaude
        confirm.toast = nil
        try write([snapshot(confirm), snapshot(confirm, scheme: .light)], to: "signout-confirm.png")
    }

    /// Audit fixtures cover the exact dimensions of the fixed settings window and the minimum
    /// usage window. The snapshot is persisted synthetic telemetry, never the user's log scan.
    func testAuditReviewSurfaces() throws {
        let now = Date()
        var stats = CLIStats(cli: .codex)
        stats.sessions = 33; stats.subagentSessions = 59
        stats.unpricedSessions = 92; stats.unpricedModels = ["fixture-unpriced-model"]
        stats.tokens = TokenTotals(input: 92_000)
        let summary = UsageStatsSummary(perCLI: [stats], total: stats, filesScanned: 92,
                                       generatedAt: now, since: now)
        let url = sandbox.root.appendingPathComponent("audit-usage.json")
        UsageStatsSnapshot(generatedAt: now, summaries: [.all: summary]).save(to: url)
        let logs = sandbox.root.appendingPathComponent("codex-fixtures")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        for i in 0..<92 {
            let lines = """
            {"timestamp":"2026-09-01T10:00:00Z","type":"session_meta","payload":{"id":"fixture-\(i)","thread_source":"\(i < 33 ? "user" : "subagent")"}}
            {"timestamp":"2026-09-01T10:00:01Z","type":"turn_context","payload":{"model":"fixture-unpriced-model"}}
            {"timestamp":"2026-09-01T10:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"output_tokens":0}}}}
            """
            try lines.write(to: logs.appendingPathComponent("rollout-fixture-\(i).jsonl"), atomically: true, encoding: .utf8)
        }
        let usage = StatsModel(roots: .init(claudeProjects: nil, codexSessions: logs, geminiTmp: nil),
                               cacheURL: nil, pricingURL: nil, summaryURL: url, rangeStore: .none)

        try FileManager.default.createDirectory(at: sandbox.root, withIntermediateDirectories: true)
        try Data(#"{"refreshIntervalSec":"300","accounts":[]}"#.utf8)
            .write(to: sandbox.root.appendingPathComponent("config.json"))
        let failed = sandbox.model()
        failed.start()

        for scheme in [ColorScheme.dark, .light] {
            let suffix = scheme == .dark ? "dark" : "light"
            let add = AddAccountPanel(preset: .init(provider: .openrouter))
            try write([snapshotView(add, size: NSSize(width: Tray.popWidth, height: 440), scheme: scheme)],
                      to: "add-preset-\(suffix).png")
            try write([snapshotView(SettingsView(model: failed), size: NSSize(width: Tray.popWidth, height: 440), scheme: scheme)],
                      to: "config-error-\(suffix).png")
            try write([snapshotView(StatsView(model: usage), size: NSSize(width: 520, height: 640), scheme: scheme)],
                      to: "usage-counts-\(suffix).png")
        }
    }

    // MARK: rendering

    private static let scale: CGFloat = 2
    private static let ground = NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1)

    /// Hosts the real popover content in an offscreen dark window and captures it at 2x. The
    /// popover's translucent material has nothing behind it offscreen, so an opaque ground of the
    /// dark popover's colour stands in for the desktop it would blur.
    private func snapshot(_ model: StatusModel, scheme: ColorScheme = .dark) throws -> NSBitmapImageRep {
        try snapshotView(MenuView(model: model), size: MenuView.contentSize(), scheme: scheme)
    }

    private func snapshotView<V: View>(_ view: V, size size0: NSSize,
                                       scheme: ColorScheme) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size0),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        let groundColor = scheme == .dark ? Self.ground : NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1)
        window.backgroundColor = groundColor
        let ground = NSView(frame: NSRect(origin: .zero, size: size0))
        ground.wantsLayer = true
        ground.layer?.backgroundColor = groundColor.cgColor
        ground.autoresizingMask = [.width, .height]
        host.frame = ground.bounds
        host.autoresizingMask = [.width, .height]
        ground.addSubview(host)
        window.contentView = ground
        window.orderBack(nil)
        defer { window.close() }

        // The list measures itself and hands the height back asynchronously (MenuView.groupsH),
        // and TrayResizer then resizes the window: let both settle.
        var last = CGSize.zero
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            host.layoutSubtreeIfNeeded()
            let s = ground.bounds.size
            if s == last { break }
            last = s
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))   // overlay / toast animations
        ground.layoutSubtreeIfNeeded()
        ground.display()

        let bounds = ground.bounds
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(bounds.width * Self.scale), pixelsHigh: Int(bounds.height * Self.scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = bounds.size
        ground.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    /// Lays the panels out left to right, top-aligned, each clipped to the popover's rounded
    /// corners, on a transparent canvas.
    private func write(_ panels: [NSBitmapImageRep], to name: String) throws {
        let gap: CGFloat = 20, radius: CGFloat = 10
        let width = panels.map(\.size.width).reduce(0, +) + gap * CGFloat(panels.count - 1)
        let height = panels.map(\.size.height).max() ?? 0
        let canvas = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * Self.scale), pixelsHigh: Int(height * Self.scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        canvas.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        var x: CGFloat = 0
        for panel in panels {
            let rect = NSRect(x: x, y: height - panel.size.height,
                              width: panel.size.width, height: panel.size.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            panel.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            x += panel.size.width + gap
        }
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(canvas.representation(using: .png, properties: [:]))
        try png.write(to: outDir.appendingPathComponent(name))
    }
}
