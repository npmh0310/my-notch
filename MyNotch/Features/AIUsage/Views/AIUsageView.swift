import Defaults
import SwiftUI

/// AI tab: accounts on the left, the selected one's quotas on the right, side by side,
/// so nothing stretches across the notch's width.
struct AIUsageView: View {
    let store: AIUsageStore

    @State private var selectedID: String?

    init(store: AIUsageStore, selectedID: String? = nil) {
        self.store = store
        _selectedID = State(initialValue: selectedID)
    }

    private var accounts: [AIAccount] { store.accounts }
    private var snapshots: [AIAccount.ID: UsageSnapshot] { store.snapshots }

    var body: some View {
        if accounts.isEmpty {
            NotchEmptyState(symbol: "sparkles",
                            text: store.hasLoaded ? "Chưa thấy tài khoản AI nào. Đăng nhập Claude Code là nó hiện ở đây." : "Đang tải…")
                .notchCard()
        } else {
            HStack(spacing: NotchLayout.gap) {
                accountList.notchCard(padding: DS.Space.s).frame(width: 200)
                if let account = selected { detail(account).notchCard() }
            }
        }
    }

    private var selected: AIAccount? {
        // Default to the first account that has numbers, not one with an expired login.
        accounts.first { $0.id == selectedID }
            ?? accounts.first { snapshots[$0.id] != nil && store.errors[$0.id] == nil }
            ?? accounts.first
    }

    private var accountList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(accounts) { account in
                    AccountRow(account: account, snapshot: snapshots[account.id], hasError: store.errors[account.id] != nil,
                               isSelected: selected == account) { selectedID = account.id }
                }
            }
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder private func detail(_ account: AIAccount) -> some View {
        let snapshot = snapshots[account.id]
        VStack(alignment: .leading, spacing: DS.Space.m) {
            NotchCardTitle(title: account.title) {
                HStack(spacing: DS.Space.s) {
                    Text(snapshot.map { RelativeTime.updated($0.updatedAt) } ?? "Chưa có số liệu")
                    if let snapshot { StatusBadge(text: snapshot.source.label) }
                    if let plan = snapshot?.plan { StatusBadge(text: plan) }
                }
            }
            if let error = store.errors[account.id] {
                AccountNotice(account: account, error: error, hasOlderData: snapshot != nil)
            }
            if let snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        // One full-width band per quota, stacked: nothing wraps and every band is the same height.
                        ForEach(snapshot.balance == nil ? snapshot.windows : []) { window in
                            WindowTile(window: window, brand: account.provider.brand,
                                       pace: store.pace(for: account, window: window),
                                       attribution: account.provider == .codex ? store.codexAttribution[account.id]?[window.id] : nil)
                        }

                        if case .gateway(let host) = account.auth {
                            GatewayUsageView(host: host, totals: snapshot.tokenTotals)
                        }
                        if let balance = snapshot.balance {
                            PrepaidUsageView(balance: balance, window: snapshot.windows.first, activity: store.deepSeekActivity)
                        }
                    }
                }
                .scrollIndicators(.never)
                if let breakdown = snapshot.breakdown {
                    Text("Tuần này: \(breakdown)").font(.system(size: DS.text(12))).foregroundStyle(NotchLayout.Ink.faint)
                }
            } else {
                NotchEmptyState(symbol: "sparkles", text: "Chưa có số liệu cho tài khoản này")
            }
        }
    }
}

/// One account in the list: brand icon, name, and its fullest quota as a figure and a short bar.
private struct AccountRow: View {
    let account: AIAccount
    let snapshot: UsageSnapshot?
    let hasError: Bool
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: account.provider.symbol)
                    .font(.system(size: DS.text(11), weight: .semibold))
                    .foregroundStyle(account.provider.brand)
                    .frame(width: 16)
                Text(account.name).font(.system(size: DS.text(13), weight: isSelected ? .semibold : .regular)).lineLimit(1)
                if hasError {
                    Circle().fill(DS.Palette.warning).frame(width: 6, height: 6).help("Số liệu cũ, xem chi tiết")
                }
                Spacer(minLength: DS.Space.xs)
                trailing
            }
            .padding(.horizontal, DS.Space.s)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? NotchLayout.Ink.selected : isHovered ? NotchLayout.Ink.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder private var trailing: some View {
        if let balance = snapshot?.balance {
            Text(balance.format(balance.total)).font(.system(size: DS.text(12)).monospacedDigit()).foregroundStyle(NotchLayout.Ink.muted)
        } else if let headline = snapshot?.headline {
            HStack(spacing: 6) {
                UsageBar(value: headline, tint: UsageBar.tint(for: headline, brand: account.provider.brand), height: 3)
                    .frame(width: 36)
                Text("\(Int((headline * 100).rounded()))%")
                    .font(.system(size: DS.text(12)).monospacedDigit())
                    .foregroundStyle(NotchLayout.Ink.muted)
                    .frame(width: 34, alignment: .trailing)
            }
        } else if let today = snapshot?.tokenTotals.first {
            Text(TokenCount.short(today.tokens)).font(.system(size: DS.text(12)).monospacedDigit()).foregroundStyle(NotchLayout.Ink.muted)
        } else {
            Text("–").foregroundStyle(NotchLayout.Ink.faint)
        }
    }
}

/// One quota as a band: name and share used on top, the bar, then when it resets and where it's heading.
private struct WindowTile: View {
    let window: UsageWindow
    let brand: Color
    var pace: UsagePace?
    var attribution: QuotaAttribution?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.title).font(.system(size: DS.text(13), weight: .medium)).lineLimit(1)
                Spacer(minLength: DS.Space.s)
                Text("\(Int((window.currentUsed * 100).rounded()))%")
                    .font(.system(size: DS.text(20), weight: .semibold).monospacedDigit())
            }
            UsageBar(value: window.currentUsed, tint: UsageBar.tint(for: window.currentUsed, brand: brand), height: 5)
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Group {
                    if window.hasReset {
                        Text("Đã reset, chờ số mới")
                    } else if let resetsAt = window.resetsAt {
                        Text("Reset sau \(RelativeTime.shortDuration(resetsAt.timeIntervalSinceNow)) · \(RelativeTime.moment(resetsAt))")
                            .help(resetsAt.formatted(date: .complete, time: .shortened))
                    }
                }
                .font(.system(size: DS.text(11)).monospacedDigit())
                .foregroundStyle(NotchLayout.Ink.faint)
                .lineLimit(1)
                Spacer(minLength: DS.Space.s)
                if let pace { PaceLine(pace: pace).lineLimit(1) }
            }
            if let attribution, !attribution.parts.isEmpty { AttributionLine(attribution: attribution) }
            if let note = window.note, !window.hasReset {
                Text(note).font(.system(size: DS.text(11))).foregroundStyle(NotchLayout.Ink.faint)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NotchLayout.Ink.hover))
    }
}

/// Accounts behind an API gateway have no quota, so show token counts instead of bars.
private struct GatewayUsageView: View {
    let host: String
    let totals: [TokenTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(totals) { total in
                HStack {
                    Text(total.title).font(DS.Typography.body)
                    Spacer()
                    Text("\(TokenCount.short(total.tokens)) tokens")
                        .font(DS.Typography.bodyMedium)
                        .monospacedDigit()
                }
            }
            Text("Via \(host) · no quota limit")
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Why the numbers may be stale, and what to run to fix it.
private struct AccountNotice: View {
    let account: AIAccount
    let error: UsageError
    let hasOlderData: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DS.Palette.warning)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DS.Typography.caption)
    }

    private var message: AttributedString {
        let command = account.loginCommand
        if account.auth == .prepaid { return prepaidMessage }
        switch error {
        case .tokenExpired, .tokenExpiredLocally:
            let stale = hasOlderData ? " Numbers below are from the last check." : ""
            return (try? AttributedString(markdown: "Login expired. Run `\(command)` to refresh it.\(stale)")) ?? ""
        case .noCredential:
            return (try? AttributedString(markdown: "Not logged in. Run `\(command)` and log in.")) ?? ""
        default:
            return AttributedString(error.localizedDescription)
        }
    }

    /// DeepSeek's key lives in claude-mem's config, not a login.
    private var prepaidMessage: AttributedString {
        let stale = hasOlderData ? " Numbers below are from the last check." : ""
        let text = switch error {
        case .noCredential: "No API key found. Set `OPENAI_COMPAT_API_KEY` in `~/.claude-mem/.env`."
        case .tokenExpired: "DeepSeek rejected the API key. Update it in `~/.claude-mem/.env`.\(stale)"
        default: "\(error.localizedDescription).\(stale)"
        }
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// Prepaid balance, what it went on, and a link to top up.
private struct PrepaidUsageView: View {
    let balance: Balance
    let window: UsageWindow?
    let activity: PrepaidActivity?

    @Default(.claudeMemDeepSeekLeftPercent) private var warnLeftPercent

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Balance").font(DS.Typography.title)
                    Text(balance.format(balance.total))
                        .font(.system(size: DS.text(22), weight: .bold).monospacedDigit())
                        .foregroundStyle(isLow ? DS.Palette.warning : .primary)
                }
                Spacer()
                Button("Top up") { Launcher.openURL(DeepSeekUsageClient.topUpURL) }
                    .controlSize(.small)
                    .clickableCursor()
            }
            if let window {
                UsageBar(value: window.used, tint: UsageBar.tint(for: window.used, brand: DS.Brand.deepseek))
                HStack {
                    Text("\(Int(((1 - window.used) * 100).rounded()))% left")
                    Spacer()
                    if let reference = activity?.reference {
                        Text("of \(balance.format(reference)) after last top-up").foregroundStyle(.secondary)
                    }
                }
                .font(DS.Typography.caption)
            }
            Text("Topped up \(balance.format(balance.toppedUp)) · Granted \(balance.format(balance.granted))")
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)

            if !balance.isAvailable {
                Warning(text: "DeepSeek is refusing requests: top up so claude-mem can keep saving memories.")
            } else if isLow {
                Warning(text: "Under \(warnLeftPercent)% left. Top up soon, or claude-mem stops saving memories.")
            }

            if let activity {
                VStack(alignment: .leading, spacing: 0) {
                    InfoRow(label: "Spent", value: spent(activity), copyable: false)
                    InfoRow(label: "Memories",
                            value: "\(activity.observationsToday) today · \(activity.observationsWeek) in 7 days",
                            copyable: false)
                        .help("Observations claude-mem's memory observer wrote with DeepSeek.")
                }
                Text(footnote(activity))
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Usage details on platform.deepseek.com ↗") { Launcher.openURL(DeepSeekUsageClient.usageURL) }
                .buttonStyle(.plain)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.accent)
                .clickableCursor()
        }
    }

    private var isLow: Bool { warnLeftPercent > 0 && (window?.used ?? 0) >= 1 - Double(warnLeftPercent) / 100 }

    private func spent(_ activity: PrepaidActivity) -> String {
        guard let today = activity.spentToday, let week = activity.spentWeek else { return "—" }
        return "\(balance.format(today)) today · \(balance.format(week)) in 7 days"
    }

    private func footnote(_ activity: PrepaidActivity) -> String {
        let since = activity.trackedSince.map { " since \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        return "Spend is worked out from balance changes MyNotch has seen\(since). Key and model come from ~/.claude-mem."
    }

    private struct Warning: View {
        let text: String

        var body: some View {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Used by VS Code 62% · claude-mem 38%", in quota points. Unknown usage is what
/// nothing on this Mac accounts for: Codex cloud, another device, or a leaked login.
private struct AttributionLine: View {
    let attribution: QuotaAttribution

    var body: some View {
        let unknown = attribution.used(by: .unknown)
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
            Image(systemName: unknown > 0 ? "exclamationmark.triangle.fill" : "person.2")
                .foregroundStyle(unknown > 0 ? DS.Palette.warning : .secondary)
            Text("Used by " + attribution.parts.map { "\($0.source.title) \(Int(($0.used * 100).rounded()))%" }
                .joined(separator: " · "))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DS.Typography.caption)
        .foregroundStyle(.secondary)
        .help(help)
    }

    private var help: String {
        var lines = ["Matched from Codex session logs on this Mac."]
        if attribution.claudeMemRequests > 0 {
            lines.append("claude-mem made \(attribution.claudeMemRequests) Codex requests in this window; those overlapping your own sessions count as yours.")
        }
        if attribution.used(by: .unknown) > 0 {
            lines.append("Unknown: usage while nothing on this Mac was calling Codex (Codex cloud, another device, or someone else with your login).")
        }
        return lines.joined(separator: "\n")
    }
}

/// "Hết ~12:40, sớm 20m" or "~85% lúc reset".
private struct PaceLine: View {
    let pace: UsagePace

    var body: some View {
        switch pace {
        case .runsOut(let at, let before):
            Label("Hết ~\(RelativeTime.moment(at)), sớm \(RelativeTime.shortDuration(before))",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: DS.text(11)))
                .foregroundStyle(DS.Palette.warning)
                .help("Theo nhịp dùng hiện tại, quota hết trước giờ reset.")
        case .onTrack(let projected):
            Label("~\(Int((projected * 100).rounded()))% lúc reset", systemImage: "gauge.with.dots.needle.33percent")
                .font(.system(size: DS.text(11)))
                .foregroundStyle(NotchLayout.Ink.faint)
                .help("Theo nhịp dùng hiện tại.")
        }
    }
}
