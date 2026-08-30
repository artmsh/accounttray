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
        VStack(alignment: .leading, spacing: 6) {
            topLine(t)
            metricsLine(t)
                .padding(.leading, 18)
        }
        .padding(.init(top: 7, leading: 14, bottom: 8, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground(t))
        .overlay(alignment: .leading) {
            if isActive {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(t.accent)
                    .frame(width: 3)
                    .padding(.vertical, 6)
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(t.text3)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .animation(.easeInOut(duration: 0.18), value: expanded)

            Text(account.email)
                .font(.system(size: 12, design: .monospaced))
                .fontWeight(.medium)
                .foregroundStyle(t.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            if let plan = vm.plan {
                Text(plan)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(t.text2)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.vertical, 1)
                    .padding(.horizontal, 5)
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
        Text("ACTIVE")
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.2)
            .foregroundStyle(t.accent)
            .padding(.vertical, 2)
            .padding(.horizontal, 7)
            .background(Capsule().fill(t.accentSoft))
            .fixedSize()
    }

    private func useButton(_ t: Tokens) -> some View {
        Text("Use")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(hoverUse ? Color.white : t.text)
            .padding(.vertical, 2)
            .padding(.horizontal, 9)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hoverUse ? t.accent : t.cardHi)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(t.hairOut, lineWidth: hoverUse ? 0 : 0.5)
            )
            .fixedSize()
            .contentShape(Rectangle())
            .onTapGesture { onUse() }
            .onHover { hoverUse = $0 }
    }

    @State private var hoverUse = false

    // MARK: metrics line

    @ViewBuilder
    private func metricsLine(_ t: Tokens) -> some View {
        HStack(spacing: 9) {
            switch vm.kind {
            case .windowed:
                CompactMetric(label: "5h", remaining: vm.h5remaining ?? 1)
                CompactMetric(label: "1w", remaining: vm.weekRemaining ?? 1)
                Spacer(minLength: 6)
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.system(size: 10))
                    Text(vm.h5reset ?? "—")
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.text2)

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
                        CompactMetric(label: shortModel(b.model), remaining: b.remaining ?? 1)
                    }
                    Spacer(minLength: 0)
                }

            case .loading:
                ProgressView()
                    .controlSize(.small)
                Text("checking…")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(t.text3)
                Spacer(minLength: 0)

            case .failed:
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("unavailable — re-login")
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.amber)
                Spacer(minLength: 0)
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
                DetailLine(title: "5-hour window",
                           reset: "Resets in \(vm.h5reset ?? "—")",
                           remaining: vm.h5remaining ?? 1,
                           usedPct: vm.h5usedPct ?? 0,
                           note: nil)
                DetailLine(title: "Weekly window",
                           reset: "Resets \(vm.weekReset ?? "—")",
                           remaining: vm.weekRemaining ?? 1,
                           usedPct: vm.weekUsedPct ?? 0,
                           note: nil)
            case .buckets:
                ForEach(vm.buckets) { b in
                    DetailLine(title: b.model,
                               reset: "Resets in \(b.reset)",
                               remaining: b.remaining ?? 1,
                               usedPct: Int(((1 - (b.remaining ?? 1)) * 100).rounded()),
                               note: nil)
                }
                if !vm.staticLimits.isEmpty {
                    staticLimits(t, vm.staticLimits)
                }
            case .balance, .loading, .failed:
                EmptyView()
            }

            if let credits = vm.credits {
                creditBalance(t, credits)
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

    private func creditBalance(_ t: Tokens, _ credits: String) -> some View {
        HStack(spacing: 8) {
            Text("Credit balance")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(t.text)
            Spacer(minLength: 8)
            Text(credits)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundStyle(t.text)
        }
        .padding(.init(top: 9, leading: 14, bottom: 9, trailing: 14))
    }

    private func footer(_ t: Tokens) -> some View {
        HStack(spacing: 10) {
            if let extra = vm.extra {
                (Text("Extra usage ")
                    + Text(extra)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(t.amber))
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.text2)
            }

            Spacer(minLength: 8)

            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Text("Manage plan")
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 11))
                .foregroundStyle(t.accent)
                .contentShape(Rectangle())
                .onTapGesture { onManage() }

                HStack(spacing: 4) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 12))
                    Text("Sign out").font(.system(size: 11))
                }
                .foregroundStyle(t.red)
                .contentShape(Rectangle())
                .onTapGesture { onSignOut() }
            }
        }
        .padding(.init(top: 4, leading: 14, bottom: 2, trailing: 14))
    }
}

// MARK: - DetailLine (prototype `DetailLine`)

private struct DetailLine: View {
    let title: String
    let reset: String
    let remaining: Double   // foundation MeterBar fill = remaining
    let usedPct: Int
    let note: String?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(t.text)
                Spacer(minLength: 8)
                Text(reset)
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.text2)
            }
            HStack(spacing: 9) {
                MeterBar(remaining: remaining,
                         color: Tray.status(remaining: remaining, scheme),
                         height: 5)
                Text("\(usedPct)% used")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(t.text)
                    .frame(width: 52, alignment: .trailing)
            }
            .padding(.top, 6)

            if let note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(t.text3)
                    .padding(.top, 4)
            }
        }
        .padding(.init(top: 9, leading: 14, bottom: 9, trailing: 14))
    }
}
