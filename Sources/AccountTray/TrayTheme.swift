import AppKit
import SwiftUI
import AccountTrayCore

// Foundation for the "Compact" tray quota manager design (handoff from claude.ai/design).
// Tokens, status palette, provider chips, meters, the menu-bar gauge glyph, and a view-model
// that maps the app's real `Result<UsageReport, Error>` into the fields the rows render.
// Everything here is keyed off `colorScheme` so the panel is system-adaptive (dark/light).

// MARK: - Color helpers

extension Color {
    /// sRGB from 0–255 channels + 0–1 alpha (matches the rgba() values in tray.css).
    init(rgba r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self = Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }
    init(hex: UInt32) {
        self = Color(.sRGB,
                     red: Double((hex >> 16) & 0xFF) / 255,
                     green: Double((hex >> 8) & 0xFF) / 255,
                     blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

// MARK: - Design tokens (.pop.dark / .pop.light in tray.css)

struct Tokens {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var bg: Color       { dark ? Color(rgba: 40, 40, 43, 0.78)   : Color(rgba: 249, 249, 251, 0.84) }
    var confirmation: Color { dark ? Color(hex: 0x28282B)       : Color(hex: 0xF9F9FB) }
    var text: Color     { dark ? Color(hex: 0xF4F4F6)            : Color(hex: 0x1D1D1F) }
    var text2: Color    { dark ? Color(rgba: 235, 235, 245, 0.62): Color(rgba: 60, 60, 67, 0.62) }
    var text3: Color    { dark ? Color(rgba: 235, 235, 245, 0.34): Color(rgba: 60, 60, 67, 0.34) }
    var hair: Color     { dark ? Color(rgba: 255, 255, 255, 0.10): Color(rgba: 0, 0, 0, 0.09) }
    var hairOut: Color  { dark ? Color(rgba: 255, 255, 255, 0.14): Color(rgba: 0, 0, 0, 0.10) }
    var card: Color     { dark ? Color(rgba: 255, 255, 255, 0.06): Color(rgba: 255, 255, 255, 0.70) }
    var cardHi: Color   { dark ? Color(rgba: 255, 255, 255, 0.10): Color(rgba: 255, 255, 255, 0.95) }
    var track: Color    { dark ? Color(rgba: 255, 255, 255, 0.16): Color(rgba: 0, 0, 0, 0.10) }
    var accent: Color   { dark ? Color(hex: 0x0A84FF)           : Color(hex: 0x007AFF) }
    var accentSoft: Color { dark ? Color(rgba: 10, 132, 255, 0.20) : Color(rgba: 0, 122, 255, 0.13) }
    var green: Color    { dark ? Color(hex: 0x30D158)           : Color(hex: 0x34C759) }
    var amber: Color    { dark ? Color(hex: 0xFF9F0A)           : Color(hex: 0xFF9500) }
    var red: Color      { dark ? Color(hex: 0xFF453A)           : Color(hex: 0xFF3B30) }
    var field: Color    { dark ? Color(rgba: 0, 0, 0, 0.24)     : Color(rgba: 255, 255, 255, 0.90) }
}

enum Tray {
    static let popWidth: CGFloat = 362
    /// Seed height for the popover's account list, used until the real content height is measured.
    static let popInitialListHeight: CGFloat = 320
    /// The list never renders shorter than this, so a single account still gets a usable window.
    static let popMinListHeight: CGFloat = 260

    /// Fuel-gauge status by REMAINING fraction (green → amber → red as it depletes).
    static func status(remaining: Double, _ scheme: ColorScheme) -> Color {
        let t = Tokens(scheme)
        if remaining < 0.15 { return t.red }
        if remaining < 0.35 { return t.amber }
        return t.green
    }

    /// The stretch the clock has passed but the spend has not — quota earned and still unspent.
    ///
    /// The status colour lifted toward white rather than faded with alpha: it has to read as the
    /// *same* fuel in a different state, and it has to survive on a translucent popover and on a
    /// menu bar whose ground is somebody's wallpaper, where a 45%-alpha green just turns muddy.
    /// Derived from `status` rather than pinned to a green, so the pale tint follows the bar when
    /// the quota runs down into amber and red.
    static func pace(remaining: Double, _ scheme: ColorScheme) -> Color {
        let base = NSColor(status(remaining: remaining, scheme)).usingColorSpace(.sRGB)
        guard let lifted = base?.blended(withFraction: scheme == .dark ? 0.55 : 0.45, of: .white)
        else { return status(remaining: remaining, scheme) }
        return Color(nsColor: lifted)
    }

    /// The "% used" the meters show, derived from a remaining fraction.
    static func usedPct(remaining: Double) -> Int { Int(((1 - remaining) * 100).rounded()) }

    /// "29d 8h" / "2h 14m" / "58m" / "<1m" countdown to a reset instant. Days past a day: a
    /// monthly window's reset is weeks out, and "704h 33m" has to be divided before it means much.
    static func countdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let s = max(0, Int(date.timeIntervalSince(now)))
        if s >= 86400 { return "\(s / 86400)d \((s % 86400) / 3600)h" }
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(String(format: "%02d", m))m" }
        if m > 0 { return "\(m)m" }
        return "<1m"
    }

    private static let weekdayFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE, MMM d"; return f
    }()
    /// "Mon, Jun 16" for the weekly-window reset.
    static func shortDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return weekdayFmt.string(from: date)
    }

    private static let monthDayFmt: DateFormatter = {
        // Pinned like `moneyFmt`: the expiry sits in a monospaced run, and "Oct 3" should not turn
        // into another language's month symbol depending on the machine.
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMM d"; return f
    }()
    /// "Oct 3" — a date further out than a weekday helps with, such as a banked reset's expiry.
    static func monthDay(_ date: Date) -> String { monthDayFmt.string(from: date) }

    private static let groupingFmt: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = ","; return f
    }()
    /// "1,500,000" — comma-grouped, matching the gemini-quota.clj reference tool.
    static func grouped(_ n: Int) -> String {
        groupingFmt.string(from: NSNumber(value: n)) ?? String(n)
    }

    static func symbol(_ currency: String?) -> String {
        switch (currency ?? "USD").uppercased() {
        case "USD": return "$"
        case "CNY", "RMB": return "¥"
        case "EUR": return "€"
        case "GBP": return "£"
        default: return (currency.map { $0 + " " }) ?? "$"
        }
    }
    /// Grouped, but deliberately NOT localised. `Tray.money` feeds a monospaced money column that
    /// sits beside other monospaced runs, and a formatter that follows the user's region would move
    /// the decimal separator, the grouping separator and the currency symbol's side depending on
    /// where the app is run — so the same account would read "$1,234.56" here and "1 234,56 $"
    /// there, and the app's own tests would pass or fail by machine. So the locale is pinned to
    /// en_US_POSIX and only the grouping is new: `Tray.grouped` already made exactly this choice
    /// for the static-limit rows, and one app should not carry two number conventions.
    private static let moneyFmt: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.decimalSeparator = "."
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        // Explicit: NumberFormatter defaults to half-even, which rounds $…​.005 down half the time
        // depending on the preceding digit. Half-up is what a money column is read as.
        f.roundingMode = .halfUp
        return f
    }()
    static func money(_ v: Double, _ currency: String?) -> String {
        symbol(currency) + (moneyFmt.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v))
    }
    /// Formatted from the `Decimal` itself: a balance that arrives as a decimal (OpenRouter's
    /// credits are parsed with `Decimal(string:)` precisely so the arithmetic is exact) must not
    /// lose that on the way to the screen by going through `Double`.
    static func money(_ v: Decimal, _ currency: String?) -> String {
        let n = NSDecimalNumber(decimal: v)
        return symbol(currency) + (moneyFmt.string(from: n) ?? n.stringValue)
    }
}

// MARK: - Provider identity (PROVIDERS in components.jsx)

struct ProviderInfo {
    let name: String
    let mark: String
    let fill: AnyShapeStyle

    static func of(_ p: ProviderID) -> ProviderInfo {
        switch p {
        // 0xD97757 is the fill the published Claude symbol carries; the menu-bar mark draws from
        // the same value, and one brand having two hexes in one app is how they drift apart.
        case .claude:   return .init(name: "Claude Code", mark: "C", fill: AnyShapeStyle(Color(hex: 0xD97757)))
        case .codex:    return .init(name: "Codex",       mark: "X", fill: AnyShapeStyle(Color(hex: 0x0E8F73)))
        // Shown as Antigravity, Google's replacement for Gemini CLI; the persisted id stays `gemini`
        // (see ProviderID). The mark stays "G": marks are unique per provider, and "A" is taken.
        case .gemini:   return .init(name: "Antigravity", mark: "G",
            fill: AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x4385F4), Color(hex: 0x9B6FD0)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
        case .deepseek: return .init(name: "DeepSeek",    mark: "D", fill: AnyShapeStyle(Color(hex: 0x4D6BFE)))
        // The API-key accounts of vendors that already have a subscription chip here carry that
        // vendor's fill unchanged — one brand, one hex — and are told apart by their mark and name.
        case .anthropicAPI: return .init(name: "Anthropic API", mark: "A", fill: AnyShapeStyle(Color(hex: 0xD97757)))
        case .openaiAPI:    return .init(name: "OpenAI API",    mark: "O", fill: AnyShapeStyle(Color(hex: 0x0E8F73)))
        case .openrouter:   return .init(name: "OpenRouter",    mark: "R", fill: AnyShapeStyle(Color(hex: 0x6467F2)))
        case .vercelAIGateway: return .init(name: "Vercel AI Gateway", mark: "V", fill: AnyShapeStyle(Color(hex: 0x111111)))
        }
    }

    /// The order providers appear in, everywhere they are listed: the popover's groups and the
    /// add-account picker. One array rather than two literals per screen, because a provider left
    /// out of one of them is an account that saves fine and is then invisible — subscriptions
    /// first, then the API-key accounts.
    static let displayOrder: [ProviderID] = [
        .claude, .codex, .gemini, .deepseek,
        .anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway,
    ]
}

// MARK: - Primitives

/// Rounded-square provider badge with its mark letter.
struct ProviderChip: View {
    let provider: ProviderID
    var size: CGFloat = 22
    var radius: CGFloat? = nil
    var body: some View {
        let info = ProviderInfo.of(provider)
        let r = radius ?? (size * 0.28).rounded()
        RoundedRectangle(cornerRadius: r, style: .continuous)
            .fill(info.fill)
            .overlay(
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            .overlay(Text(info.mark).font(.system(size: size * 0.52, weight: .heavy)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

/// Capsule meter; `fill` (0–1) is the painted portion, min 2.5% so it never vanishes.
///
/// Given a `pace`, it reads the way the menu-bar gauge does (`GlanceFormat.segments`): spend, then
/// the stretch where spend and the clock disagree, then what neither has reached. Same three
/// quantities, same colours — a window that looks alarming in the menu bar has to look alarming
/// when the popover is opened to find out why.
struct MeterBar: View {
    /// Fraction of the track to paint, 0…1. Callers pass whatever the number next to the bar
    /// means: the detail rows read "% used", the compact row reads "% remaining".
    let fill: Double
    let color: Color
    /// Elapsed share of the window, when the reset time says. Without it the bar stays the plain
    /// two-part meter rather than inventing a pace mark.
    var pace: Double?
    var height: CGFloat = 6
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)
        GeometryReader { geo in
            Capsule().fill(t.track)
                .overlay(alignment: .leading) { segments(t, width: geo.size.width) }
                .clipShape(Capsule())
        }
        .frame(height: height)
    }

    @ViewBuilder private func segments(_ t: Tokens, width: CGFloat) -> some View {
        if let pace {
            let s = GlanceFormat.segments(spentPercent: fill * 100, elapsedFraction: pace)
            let spent = s.aheadOfPace ? s.lead + s.gap : s.lead
            HStack(spacing: 0) {
                Rectangle().fill(color).frame(width: width * s.lead)
                // The 1pt hairline is punched out of the group, not painted over it: the popover's
                // ground is translucent material, so any "divider colour" would be wrong against it.
                Rectangle().fill(.white).frame(width: s.lead > 0 && s.gap > 0 ? 1 : 0)
                    .blendMode(.destinationOut)
                Rectangle()
                    .fill(s.aheadOfPace ? t.red : Tray.pace(remaining: 1 - spent, scheme))
                    .frame(width: max(0, width * s.gap - (s.lead > 0 && s.gap > 0 ? 1 : 0)))
            }
            .compositingGroup()
        } else {
            Capsule().fill(color).frame(width: width * CGFloat(min(max(fill, 0.025), 1)))
        }
    }
}

/// Compact "5h ▮ 78%" metric used on the account row. Reads the same way as the detail
/// rows it collapses: the number and the bar are BOTH "used", the colour is by remaining.
struct CompactMetric: View {
    let label: String
    let remaining: Double
    let usedPct: Int
    var caption: String? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let col = Tray.status(remaining: remaining, scheme)
        let t = Tokens(scheme)
        VStack(alignment: .leading, spacing: 3) {
            if let caption {
                Text(caption).font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(t.text2)
            }
            HStack(alignment: .center, spacing: 5) {
                Text(label)
                    .foregroundStyle(t.text3)
                    .fontWeight(.semibold)
                    .frame(minWidth: 14, alignment: .leading)
                MeterBar(fill: Double(usedPct) / 100, color: col, height: 5).frame(width: 30)
                Text("\(usedPct)%")
                    .foregroundStyle(col)
                    .fontWeight(.bold)
                    .frame(minWidth: 28, alignment: .trailing)
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .fixedSize()
    }
}

/// The menu-bar gauge glyph (arc + needle + hub), from the Gauge component in components.jsx.
/// Uses `.foreground` shading so it picks up the environment `foregroundStyle` — callers set color
/// via `.foregroundStyle(color)` rather than a constructor parameter.
struct GaugeGlyph: View {
    var size: CGFloat = 15
    var stroke: CGFloat = 1.6
    var body: some View {
        Canvas { ctx, sz in
            let s = sz.width / 16
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var arc = Path()
            arc.addArc(center: P(8, 11), radius: 5.5 * s,
                       startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            ctx.stroke(arc, with: .foreground, style: StrokeStyle(lineWidth: stroke * s, lineCap: .round))
            var needle = Path(); needle.move(to: P(8, 8.5)); needle.addLine(to: P(11, 6.1))
            ctx.stroke(needle, with: .foreground, style: StrokeStyle(lineWidth: stroke * 1.05 * s, lineCap: .round))
            let d = 1.2 * s
            let hub = Path(ellipseIn: CGRect(x: P(8, 8.6).x - d / 2, y: P(8, 8.6).y - d / 2, width: d, height: d))
            ctx.fill(hub, with: .foreground)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Row view-model (maps the real UsageReport → display fields)

struct RowVM {
    enum Kind {
        case loading, failed, windowed, buckets, balance
        /// Metered API spend and nothing else to meter it against (Anthropic / OpenAI admin keys,
        /// OpenRouter inference keys). Same one-line shape as `.balance`.
        case spend
        /// A valid credential that is not entitled to read what this row would show — an ordinary
        /// Anthropic or OpenAI key, an OpenRouter key that is not a management key. It is an
        /// account in good standing, so it must not read as `.failed`.
        case unavailable
        /// The stored grant is dead or was minted by the wrong client: only a new sign-in brings
        /// the row back (`FetchFailure.needsLogin`). Distinct from `.failed`, which the next
        /// refresh may clear on its own.
        case needsLogin
        /// A router-owned account (`Account.refreshedBy`) whose stored token was refused. The
        /// login is live in the router, and AccountTray may not refresh it, so this is neither a
        /// sign-out nor a failure the next refresh clears: a quiet line, no action.
        case routerOwned
    }
    /// What a `.routerOwned` row says, naming the owner.
    static func routerOwnedText(_ owner: String) -> String {
        "refreshed by \(owner) · usage unavailable here"
    }
    /// A `.routerOwned` row whose router said why it refused the delegation, in its own words.
    static func routerRefusedText(_ owner: String, reason: String) -> String {
        "\(owner): \(reason)"
    }
    static func routerRefusedHelp(_ owner: String, reason: String) -> String {
        "Refreshed by \(owner), which refused AccountTray's delegation: \(reason). AccountTray asks "
            + "for a new delegation at most once an hour. Signing in here would not help: the router "
            + "holds this login."
    }
    /// The longer form, for the tooltip and accessibility label.
    static func routerOwnedHelp(_ owner: String) -> String {
        "Refreshed by \(owner). AccountTray does not refresh this login, and the access token it "
            + "holds has expired, so usage is not readable here. Nothing is wrong with the login."
    }
    /// What a `.needsLogin` row says: an OAuth grant is signed out, a pasted key was rejected.
    static func needsLoginText(_ provider: ProviderID) -> String {
        switch provider {
        case .claude, .codex, .gemini: return "signed out"
        case .deepseek, .anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway: return "key rejected"
        }
    }
    struct WindowVM: Identifiable {
        let id = UUID()
        let label: String
        let title: String
        let scope: String?
        let remaining: Double
        let usedPct: Int
        let resetText: String?
        let elapsed: Double?
    }
    struct BucketVM: Identifiable { let id = UUID(); let model: String; let remaining: Double?; let reset: String }
    struct StaticLimitVM: Identifiable { let id = UUID(); let model: String; let text: String }

    let kind: Kind
    /// The router's reason, on a `.routerOwned` row whose delegation it refused.
    let routerReason: String?
    let plan: String?
    // windowed (Claude / Codex)
    let windows: [WindowVM]
    let primaryReset: String?
    let primaryResetHelp: String?

    /// Duration alone is ambiguous when the two visible meters belong to different model pools.
    var compactWindowsNeedScopes: Bool {
        windows.count >= 2 && windows[0].label == windows[1].label
            && windows[0].scope != windows[1].scope
    }

    var h5remaining: Double? { windows.first?.remaining }
    var h5reset: String? { primaryReset }
    var h5usedPct: Int? { windows.first?.usedPct }
    var h5elapsed: Double? { windows.first?.elapsed }
    var weekRemaining: Double? { windows.count > 1 ? windows[1].remaining : nil }
    var weekReset: String? { windows.count > 1 ? windows[1].resetText : nil }
    var weekUsedPct: Int? { windows.count > 1 ? windows[1].usedPct : nil }
    var weekElapsed: Double? { windows.count > 1 ? windows[1].elapsed : nil }

    // gemini rolling buckets
    let buckets: [BucketVM]
    // gemini optional static RPM/RPD/TPM/TPD ceilings (gcpProject-gated)
    let staticLimits: [StaticLimitVM]
    // money
    let extra: String?         // "$3.20" spent
    let extraLimit: String?    // "$50.00" monthly ceiling, when the provider reports one
    let extraSpending: Bool    // overage money has actually been spent — the alarm state
    let extraLabel: String     // "Extra" (Claude's overage) / "Spend · month" / "Spend · total"
    let extraIsOverage: Bool   // spend past a subscription, vs. ordinary metered API spend
    /// Sections this credential cannot read, one quiet sentence each.
    let notes: [String]
    let credits: String?       // "$12.40" balance
    let renews: String?        // next billing date
    /// Banked usage-limit resets, nil unless there is at least one — zero is not news.
    let resetCreditCount: Int?
    /// "2 · next expires Oct 3" (or just "2" without an expiry), for the detail panel.
    let resetCreditText: String?

    /// Compact label, detail title, and whether the reset reads as a date rather than a countdown.
    /// A model-scoped window keeps its period's compact label but is titled by its model — Claude
    /// reports three weekly windows, and the detail panel lists every one.
    static func formatWindow(label: String) -> (compact: String, title: String, isLong: Bool) {
        let period = WindowPeriod(label: label)
        let base: (compact: String, title: String, isLong: Bool)
        switch period.length {
        case .hours(let n): base = ("\(n)h", "\(n)-hour window", false)
        case .day:          base = ("1d", "Daily window", true)
        case .week:         base = ("1w", "Weekly window", true)
        case .month:        base = ("1m", "Monthly window", true)
        case nil:           return (label, "\(label) window", false)
        }
        guard let scope = period.scope else { return base }
        let noun = base.title.replacingOccurrences(of: " window", with: "")
        return (base.compact, "\(noun) · \(scope)", base.isLong)
    }

    init(account: Account, result: Result<UsageReport, Error>?, now: Date = Date()) {
        switch result {
        case .none:
            kind = .loading; plan = nil; routerReason = nil
            windows = []; primaryReset = nil; primaryResetHelp = nil
            buckets = []; staticLimits = []; extra = nil; extraLimit = nil
            extraSpending = false; extraLabel = "Extra"; extraIsOverage = true; notes = []
            credits = nil; renews = nil; resetCreditCount = nil; resetCreditText = nil
        case .failure(let error):
            if error is RouterOwnedTokenRefused || error is RouterDelegationRefused { kind = .routerOwned }
            else { kind = FetchFailure.needsLogin(error) ? .needsLogin : .failed }
            routerReason = (error as? RouterDelegationRefused)?.reason
            plan = nil
            windows = []; primaryReset = nil; primaryResetHelp = nil
            buckets = []; staticLimits = []; extra = nil; extraLimit = nil
            extraSpending = false; extraLabel = "Extra"; extraIsOverage = true; notes = []
            credits = nil; renews = nil; resetCreditCount = nil; resetCreditText = nil
        case .success(let r):
            plan = r.plan; routerReason = nil
            if let rc = r.resetCredits, rc.count > 0 {
                resetCreditCount = rc.count
                resetCreditText = "\(rc.count)" + (rc.nextExpiry.map { " · next expires \(Tray.monthDay($0))" } ?? "")
            } else {
                resetCreditCount = nil; resetCreditText = nil
            }
            // money
            // Extra usage reads as spend *against a ceiling*: an enabled account with nothing
            // spent yet still has a limit worth showing, so the figure is gated on `isEnabled`
            // rather than on the spend. Only when the provider reports no ceiling does the row
            // fall back to spend alone — and then a zero spend has nothing to say.
            notes = r.unavailable.map { $0.message }
            extraLabel = r.extra?.label ?? "Extra"
            extraIsOverage = r.extra?.isOverage ?? true
            if let e = r.extra, e.isEnabled {
                let used = e.usedCredits ?? 0
                // The alarm is for *overage* — money spent past a subscription. Metered API spend
                // is what an API key is for, so it reports the same figure without the warning.
                extraSpending = e.isOverage && used > 0
                if let limit = e.monthlyLimit {
                    extra = Tray.money(used, e.currency)
                    extraLimit = Tray.money(limit, e.currency)
                } else if used > 0 || (!e.isOverage && r.balance.isEmpty) {
                    // "Nothing spent, nothing to say" is an *overage* rule: an untouched extra-usage
                    // ceiling is not news, and neither is a zero beside a balance. But when metered
                    // spend is the only money the row has, "$0.00 this month" is the whole reading —
                    // suppressing it drops the row into the balance branch below, which then claims
                    // a credit balance the Anthropic and OpenAI platform APIs do not have at all.
                    extra = Tray.money(used, e.currency); extraLimit = nil
                } else {
                    extra = nil; extraLimit = nil
                }
            } else { extra = nil; extraLimit = nil; extraSpending = false }
            if let bal = r.balance.first {
                credits = Tray.money(bal.total, bal.currency)
            } else { credits = nil }
            renews = r.nextBilling.map { Tray.shortDate($0) }

            if !r.windows.isEmpty {
                kind = .windowed
                windows = r.windows.map { w in
                    let (compactLabel, detailTitle, isLong) = Self.formatWindow(label: w.label)
                    let remaining = 1 - min(max(w.usedPercent / 100, 0), 1)
                    let usedPct = Int(w.usedPercent.rounded())
                    let resetText: String?
                    if let resetDate = w.resetsAt {
                        if isLong {
                            resetText = "Resets \(Tray.shortDate(resetDate))"
                        } else {
                            resetText = "Resets in \(Tray.countdown(to: resetDate, now: now))"
                        }
                    } else {
                        resetText = nil
                    }
                    let elapsed = GlanceFormat.elapsedFraction(
                        resetsAt: w.resetsAt,
                        windowSeconds: GlanceFormat.windowSeconds(forLabel: w.label),
                        now: now)
                    return WindowVM(
                        label: compactLabel,
                        title: detailTitle,
                        scope: WindowPeriod(label: w.label).scope,
                        remaining: remaining,
                        usedPct: usedPct,
                        resetText: resetText,
                        elapsed: elapsed)
                }
                let planWide = r.windows.filter { WindowPeriod(label: $0.label).scope == nil }
                let candidates = planWide.isEmpty ? r.windows : planWide
                let exhausted = candidates.filter { $0.usedPercent >= 100 }
                var clockWindow = candidates.first
                if !exhausted.isEmpty {
                    // All blockers must roll over before capacity returns. An unknown reset on
                    // any blocker means there is no honest recovery countdown to show.
                    clockWindow = exhausted.allSatisfy { $0.resetsAt != nil }
                        ? exhausted.max { $0.resetsAt! < $1.resetsAt! } : nil
                } else {
                    clockWindow = candidates.first { !Self.formatWindow(label: $0.label).isLong }
                        ?? candidates.first
                }
                primaryReset = clockWindow?.resetsAt.map { Tray.countdown(to: $0, now: now) }
                if let clockWindow, let primaryReset {
                    primaryResetHelp = "\(Self.formatWindow(label: clockWindow.label).title) resets in \(primaryReset)"
                } else { primaryResetHelp = nil }
                buckets = []; staticLimits = []
            } else if !r.buckets.isEmpty {
                kind = .buckets
                windows = []; primaryReset = nil; primaryResetHelp = nil
                buckets = r.buckets.map {
                    BucketVM(model: $0.model, remaining: $0.remainingFraction,
                             reset: Tray.countdown(to: $0.resetsAt, now: now))
                }
                staticLimits = r.staticLimits.map {
                    StaticLimitVM(model: $0.model, text: Self.staticLimitText($0))
                }
            } else {
                // Money, in falling order of what the row can actually say. A key that has spent
                // nothing yet and carries a reason leads with the reason — "Balance needs a
                // management key" is the news on an OpenRouter key's first day, not "$0.00".
                let spent = (r.extra?.usedCredits ?? 0) > 0
                if !r.balance.isEmpty { kind = .balance }
                else if !notes.isEmpty && !spent { kind = .unavailable }
                else if extra != nil { kind = .spend }
                else if !notes.isEmpty { kind = .unavailable }
                else { kind = .balance }
                windows = []; primaryReset = nil; primaryResetHelp = nil
                buckets = []; staticLimits = []
            }
        }
    }

    /// "RPM 1,000 · RPD 50,000 · TPM 4,000,000 · TPD 5,000,000"
    private static func staticLimitText(_ l: StaticLimit) -> String {
        let parts: [(String, Int?)] = [("RPM", l.rpm), ("RPD", l.rpd), ("TPM", l.tpm), ("TPD", l.tpd)]
        return parts.compactMap { label, v in v.map { "\(label) \(Tray.grouped($0))" } }
            .joined(separator: " · ")
    }
}
