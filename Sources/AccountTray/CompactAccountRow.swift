import SwiftUI
import AccountTrayCore

// MARK: - Account row (prototype `CRow`) + expanded detail (`Detail` / `DetailLine`)

struct CompactAccountRow: View {
    let account: Account
    let vm: RowVM
    let isActive: Bool
    let canSwitch: Bool          // claude/codex → "Use" when inactive; else no Use button
    let isLast: Bool             // last row in its provider group (drop bottom hairline unless expanded)
    let expanded: Bool
    var onToggle: () -> Void = {}
    var onUse: () -> Void = {}
    var onManage: () -> Void = {}
    var onSignOut: () -> Void = {}
    var onSignInAgain: () -> Void = {}

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let t = Tokens(scheme)
        VStack(spacing: 0) {
            row(t)
            if expanded {
                AccountDetail(vm: vm, onManage: onManage, onSignOut: onSignOut)
            }
        }
    }

    // MARK: row

    @ViewBuilder
    private func row(_ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            topLine(t)
            metricsLine(t)
                .padding(.leading, 19)
        }
        .padding(.init(top: 8, leading: 14, bottom: 9, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground(t))
        .overlay(alignment: .leading) {
            if isActive {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(t.accent)
                    .frame(width: 3)
                    .padding(.vertical, 7)
            }
        }
        .overlay(alignment: .bottom) {
            if !(isLast && !expanded) {
                Rectangle().fill(t.hair).frame(height: 0.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onToggle() }
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private func rowBackground(_ t: Tokens) -> some View {
        if isActive {
            t.accentSoft
        } else if hovering {
            t.card
        } else {
            Color.clear
        }
    }

    // MARK: top line

    @ViewBuilder
    private func topLine(_ t: Tokens) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(t.text3)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: expanded)

            Text(account.email)
                .font(.system(size: 12, design: .monospaced))
                .fontWeight(.medium)
                .foregroundStyle(t.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

            if let plan = vm.plan {
                Text(plan)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(t.text2)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.vertical, 1.5)
                    .padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.card))
            }

            Spacer(minLength: 6)

            if isActive {
                activePill(t)
            } else if canSwitch {
                useButton(t)
            }
        }
    }

    private func activePill(_ t: Tokens) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(t.accent)
                .frame(width: 5, height: 5)
            Text("Active")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.1)
                .foregroundStyle(t.accent)
        }
        .padding(.vertical, 2.5)
        .padding(.horizontal, 8)
        .background(Capsule().fill(t.accentSoft))
        .fixedSize()
    }

    private func useButton(_ t: Tokens) -> some View {
        Button(action: onUse) {
            Text("Use")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hoverUse ? Color.white : t.text)
                .padding(.vertical, 3)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hoverUse ? t.accent : t.cardHi)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(t.hairOut, lineWidth: hoverUse ? 0 : 0.5)
                )
                .fixedSize()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoverUse = $0 }
        .accessibilityLabel("Use \(account.email)")
        .accessibilityIdentifier("useAccount-\(account.poolKey)")
    }

    @State private var hoverUse = false

    // MARK: metrics line

    @ViewBuilder
    private func metricsLine(_ t: Tokens) -> some View {
        HStack(alignment: .center, spacing: 10) {
            switch vm.kind {
            case .windowed:
                ForEach(vm.windows.prefix(2)) { win in
                    CompactMetric(label: win.label, remaining: win.remaining,
                                  usedPct: win.usedPct, caption: vm.compactWindowsNeedScopes ? win.scope : nil)
                        .help(win.title)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(win.title), \(win.usedPct)% used")
                }
                Spacer(minLength: 4)
                if let banked = vm.resetCreditCount {
                    // Banked usage-limit resets. The plan chip's quiet shape, not an accent: it is
                    // a spare the user holds, not a state that wants attention.
                    Text("↺\(banked)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(t.text2)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.vertical, 1.5)
                        .padding(.horizontal, 5)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.card))
                        .help("\(banked) banked usage-limit reset\(banked == 1 ? "" : "s")")
                }
                if let reset = vm.primaryReset {
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                            .font(.system(size: 9.5))
                        Text(reset)
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(t.text3)
                    .help(vm.primaryResetHelp ?? "")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(vm.primaryResetHelp ?? reset)
                }

            case .balance:
                (Text("credits ")
                    + Text(vm.credits ?? "—").fontWeight(.bold).foregroundColor(t.text)
                    + Text(" · pay-as-you-go"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(t.text2)

            case .buckets:
                if vm.buckets.isEmpty {
                    Text("rolling quota")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(t.text2)
                } else {
                    ForEach(vm.buckets.prefix(2)) { b in
                        CompactMetric(label: shortModel(b.model), remaining: b.remaining ?? 1,
                                      usedPct: Tray.usedPct(remaining: b.remaining ?? 1))
                    }
                    Spacer(minLength: 0)
                }

            case .spend:
                // Same one-line shape as the balance row above it: what was spent, and the ceiling
                // when the provider reports one. No alarm colour — metered API spend is the point
                // of an API key, not an overage.
                // `.spend` is only chosen when there is a figure to show, so the binding is the
                // invariant rather than a fallback dash that could never be drawn.
                if let spent = vm.extra {
                    (Text(vm.extraLabel.lowercased() + " ")
                        + Text(spent).fontWeight(.bold).foregroundColor(t.text)
                        + Text(vm.extraLimit.map { " / \($0)" } ?? ""))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(t.text2)
                }

            case .unavailable:
                // A working credential that is not entitled to this reading. Deliberately the
                // quietest line in the row — `text2`, no icon, no amber — because nothing is wrong.
                // Same: `.unavailable` is only chosen when there is a note to print.
                if let note = vm.notes.first {
                    Text(note)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(t.text2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

            case .loading:
                ProgressView()
                    .controlSize(.mini)
                Text("fetching…")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(t.text3)
                Spacer(minLength: 0)

            case .failed:
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text("unavailable — retrying")
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.amber)
                Spacer(minLength: 0)

            case .routerOwned:
                // Same quiet register as `.unavailable`: `text2`, no amber, no action — the login
                // is fine, it just belongs to the router (switchyard#186).
                let owner = account.refreshedBy ?? Account.switchyard
                let text = vm.routerReason.map { RowVM.routerRefusedText(owner, reason: $0) }
                    ?? RowVM.routerOwnedText(owner)
                let help = vm.routerReason.map { RowVM.routerRefusedHelp(owner, reason: $0) }
                    ?? RowVM.routerOwnedHelp(owner)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10))
                    Text(text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.text2)
                .help(help)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(help)
                Spacer(minLength: 0)

            case .needsLogin:
                HStack(spacing: 4) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 10))
                    Text(RowVM.needsLoginText(account.provider))
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.amber)
                Spacer(minLength: 0)
                Button(action: onSignInAgain) {
                    Text("Sign in again").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(t.accent)
                .accessibilityIdentifier("signInAgain")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shortModel(_ model: String) -> String {
        if let slash = model.lastIndex(of: "/") {
            return String(model[model.index(after: slash)...])
        }
        return model
    }
}

// MARK: - Detail (prototype `Detail`)

struct AccountDetail: View {
    let vm: RowVM
    var onManage: () -> Void = {}
    var onSignOut: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)
        VStack(spacing: 0) {
            switch vm.kind {
            case .windowed:
                ForEach(Array(vm.windows.enumerated()), id: \.element.id) { idx, win in
                    if idx > 0 {
                        Rectangle().fill(t.hair).frame(height: 0.5).padding(.horizontal, 14)
                    }
                    DetailLine(title: win.title,
                               reset: win.resetText ?? "—",
                               remaining: win.remaining,
                               usedPct: win.usedPct,
                               elapsed: win.elapsed,
                               note: nil)
                }
            case .buckets:
                ForEach(vm.buckets) { b in
                    DetailLine(title: b.model,
                               reset: "Resets in \(b.reset)",
                               remaining: b.remaining ?? 1,
                               usedPct: Tray.usedPct(remaining: b.remaining ?? 1),
                               // Rolling buckets report no window length, so there is no clock
                               // to place a pace mark against.
                               elapsed: nil,
                               note: nil)
                    Rectangle().fill(t.hair).frame(height: 0.5).padding(.horizontal, 14)
                }
                if !vm.staticLimits.isEmpty {
                    staticLimits(t, vm.staticLimits)
                }
            case .balance, .spend, .unavailable, .loading, .failed, .needsLogin, .routerOwned:
                EmptyView()
            }

            if let banked = vm.resetCreditText {
                bankedResets(t, banked)
            }

            if let credits = vm.credits {
                creditBalance(t, credits)
            }

            // Metered API spend gets a row of its own rather than the footer's overage line: with
            // a ceiling ("Spend · month $12.40 / $100.00") it does not fit beside "Manage plan",
            // and the footer's job is to leave the actions their intrinsic width. Same shape as the
            // credit-balance row above — label left, figure right — in `text` rather than `green`,
            // which stays the balance's colour.
            if let spent = vm.extra, !vm.extraIsOverage {
                spendLine(t, label: vm.extraLabel, spent: spent, limit: vm.extraLimit)
            }

            // A `.unavailable` row already prints its first note as the collapsed line; repeating
            // it here would say the same sentence twice in one row.
            let detailNotes = vm.kind == .unavailable ? Array(vm.notes.dropFirst()) : vm.notes
            if !detailNotes.isEmpty {
                notes(t, detailNotes)
            }

            footer(t)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.field)
        .padding(.init(top: 2, leading: 0, bottom: 8, trailing: 0))
    }

    private func staticLimits(_ t: Tokens, _ limits: [RowVM.StaticLimitVM]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Project quota (static)")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(t.text2)
            ForEach(limits) { l in
                (Text(l.model + "  ").fontWeight(.semibold) + Text(l.text))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(t.text2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.init(top: 6, leading: 14, bottom: 6, trailing: 14))
    }

    /// What this credential is not entitled to read, and which key kind would read it. A quiet
    /// secondary line: it is a property of the key, not a failure, and it will not change between
    /// refreshes.
    private func notes(_ t: Tokens, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines, id: \.self) { line in
                HStack(spacing: 5) {
                    Image(systemName: "key").font(.system(size: 9.5))
                    Text(line).font(.system(size: 10.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(t.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.init(top: 6, leading: 14, bottom: 4, trailing: 14))
    }

    private func spendLine(_ t: Tokens, label: String, spent: String, limit: String?) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(t.text)
            Spacer(minLength: 8)
            (Text(spent).fontWeight(.bold) + Text(limit.map { " / \($0)" } ?? "")
                .foregroundColor(t.text2))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(t.text)
        }
        .padding(.init(top: 8, leading: 14, bottom: 8, trailing: 14))
    }

    /// Banked usage-limit resets: how many, and when the first of them lapses. Not titled "Resets" —
    /// every window line above already reads "Resets …" for its own rollover.
    private func bankedResets(_ t: Tokens, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text("Banked resets")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(t.text)
            Spacer(minLength: 8)
            Text(text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.text2)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.init(top: 8, leading: 14, bottom: 8, trailing: 14))
    }

    private func creditBalance(_ t: Tokens, _ credits: String) -> some View {
        HStack(spacing: 8) {
            Text("Credit balance")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(t.text)
            Spacer(minLength: 8)
            Text(credits)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundStyle(t.green)
        }
        .padding(.init(top: 8, leading: 14, bottom: 8, trailing: 14))
    }

    private func footer(_ t: Tokens) -> some View {
        HStack(spacing: 10) {
            if let extra = vm.extra, vm.extraIsOverage {
                HStack(spacing: 4) {
                    // The alert glyph marks money actually being spent. An account that has
                    // merely switched extra usage on, and spent nothing, is not a warning —
                    // it still shows "$0.00 / $50.00", just without the alarm beside it.
                    if vm.extraSpending {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(t.amber)
                    }
                    // The limit run stays monospaced at the same size — a proportional number
                    // beside a mono one reads as a glyph bug, not as hierarchy. Secondary comes
                    // from weight and `text2`, the way the static-limit rows above do it.
                    // Amber is the overage colour, and only that: an API key's metered spend is
                    // the same line without the alarm, in `text`.
                    // The caption and the money run are two Texts rather than one concatenation,
                    // and that split is the whole point. `.fixedSize()` below keeps the actions
                    // whole and the spacer collapses to its minimum, but past that the line had
                    // nowhere left to go and wrapped — orphaning the "/" at the end of the first
                    // row and growing the footer taller than every other account's. Four-digit
                    // money reaches that point, and grouping the thousands made it longer still.
                    // So the caption is the part that gives way (tail-truncated, low layout
                    // priority) and the figures stay whole: "Extra" is recoverable from the row,
                    // "$1,23…" is not.
                    Text(vm.extraLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(t.text2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(0)
                    // Amber unconditionally: this whole branch is guarded on `extraIsOverage`
                    // above, and a ternary here would read as if the footer also drew the
                    // non-overage case — which it does not, and must not.
                    (Text(extra)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(t.amber)
                        + Text(vm.extraLimit.map { " / \($0)" } ?? "")
                            .font(.system(size: 10.5, design: .monospaced)))
                        .font(.system(size: 10.5))
                        .foregroundStyle(t.text2)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Button(action: onManage) {
                    HStack(spacing: 3) {
                        Text("Manage plan")
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(t.accent)
                }
                .buttonStyle(.plain)

                Button(action: onSignOut) {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 11))
                        Text("Sign out").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(t.red)
                }
                .buttonStyle(.plain)
            }
            // The actions keep their intrinsic width: the spend line grew a "/ limit" run, and
            // without this the extra glyphs are taken out of "Manage plan", which then wraps to
            // two lines. A button label that wraps reads as a broken control.
            .fixedSize()
        }
        .padding(.init(top: 5, leading: 14, bottom: 2, trailing: 14))
    }
}

// MARK: - DetailLine (prototype `DetailLine`)

private struct DetailLine: View {
    let title: String
    let reset: String
    let remaining: Double   // drives the status colour (Tray.status keys off remaining)
    let usedPct: Int        // …and the bar, which fills with what the "% used" label says
    let elapsed: Double?    // …and its pace mark, when the window's reset time gives one
    let note: String?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)
        let col = Tray.status(remaining: remaining, scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(t.text)
                Spacer(minLength: 8)
                Text(reset)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(t.text3)
            }
            HStack(spacing: 9) {
                MeterBar(fill: Double(usedPct) / 100,
                         color: col,
                         pace: elapsed,
                         height: 6)
                Text("\(usedPct)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(col)
                    .frame(width: 34, alignment: .trailing)
                Text("used")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(t.text3)
            }
            .padding(.top, 7)

            if let note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(t.text3)
                    .padding(.top, 4)
            }
        }
        .padding(.init(top: 10, leading: 14, bottom: 10, trailing: 14))
    }
}
