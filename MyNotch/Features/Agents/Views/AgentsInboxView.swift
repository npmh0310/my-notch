import SwiftUI

/// The Agents tab as one inbox (before the per-project view, AgentsView): what needs you, what runs, what ended.
/// Kept, unused, in case the flat list comes back.
struct AgentsInboxView: View {
    let items: [AgentItem]
    /// ai-worker dispatches still holding a slot, and the limit.
    var liveDispatches = 0
    var maxWorkers = 2
    /// Email → account name ("tp"), from the AI tab's Claude accounts.
    var accountNames: [String: String] = [:]
    var onOpen: (AgentItem) -> Void = { _ in }

    @State private var expanded: Set<AgentItem.ID> = []
    @State private var showsOlder = false

    private static let recent: TimeInterval = 2 * 3600

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let needs = items.filter { $0.group == .needsYou }
            let running = items.filter { $0.group == .running }
            let finished = items.filter { $0.group == .finished }
            let recent = finished.filter { now.timeIntervalSince($0.updated) < Self.recent }
            if needs.isEmpty && running.isEmpty && recent.isEmpty {
                empty(last: finished.first, now: now)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        header(needs: needs.count, running: running.count)
                        if !needs.isEmpty {
                            SectionLabel(text: "Cần bạn", tint: DS.Palette.warning)
                            ForEach(needs) { item in
                                NeedsYouCard(item: item, now: now) { onOpen(item) }
                            }
                        }
                        if !running.isEmpty {
                            SectionLabel(text: "Đang chạy")
                            rows(running, now: now)
                        }
                        let shown = showsOlder ? finished : recent
                        if !shown.isEmpty || finished.count > recent.count {
                            HStack {
                                SectionLabel(text: showsOlder ? "Đã xong" : "Xong 2 giờ qua")
                                Spacer()
                                if finished.count > recent.count {
                                    Button(showsOlder ? "Ẩn cũ hơn" : "+\(finished.count - recent.count) cũ hơn") {
                                        withAnimation(.easeOut(duration: 0.15)) { showsOlder.toggle() }
                                    }
                                    .buttonStyle(.plain).font(DS.Typography.caption).foregroundStyle(.secondary).clickableCursor()
                                }
                            }
                            if !shown.isEmpty { rows(shown, now: now) }
                        }
                    }
                    .padding(DS.Space.s)
                }
                .scrollIndicators(.never)
                .notchCard()
            }
        }
    }

    /// Agents  2 cần bạn · 1 đang chạy · factory 1/2 slot
    private func header(needs: Int, running: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Text("Agents").font(DS.Typography.title)
            Text([needs > 0 ? "\(needs) cần bạn" : nil, running > 0 ? "\(running) đang chạy" : nil,
                  liveDispatches > 0 ? "factory \(liveDispatches)/\(maxWorkers) slot" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(DS.Typography.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, DS.Space.xs)
    }

    private func rows(_ items: [AgentItem], now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                AgentRow(item: item, now: now, accountNames: accountNames, isExpanded: expanded.contains(item.id)) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if expanded.remove(item.id) == nil { expanded.insert(item.id) }
                    }
                }
            }
        }
        .padding(DS.Space.xs)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func empty(last: AgentItem?, now: Date) -> some View {
        EmptyState(symbol: "terminal", title: "Không có agent nào đang chạy",
                   message: last.map { "Xong gần nhất: \($0.title) · \(RelativeTime.shortDuration(now.timeIntervalSince($0.updated)))" }
                       ?? "Mở Claude Code hoặc Codex, hoặc giao việc bằng ai-worker. Chưa thấy thì chạy “make hooks” trong repo MyNotch.")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .notchCard()
    }
}

/// CẦN BẠN
private struct SectionLabel: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: DS.text(11), weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(tint == .secondary ? AnyShapeStyle(.tertiary) : AnyShapeStyle(tint))
            .padding(.horizontal, DS.Space.xs)
            .padding(.top, DS.Space.xxs)
    }
}

/// codex  claude
struct AgentChip: View {
    let agent: String

    var body: some View {
        let tint = agent == "claude" ? DS.Brand.claude : DS.Brand.codex
        Text(agent)
            .font(.system(size: DS.text(11), weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint.opacity(0.14)))
            .fixedSize()
    }
}

/// ┌ codex  E1: kiểm luồng factory  my-notch/factory-e2e  mech  46m   [Mở terminal] ┐
/// └ Chờ duyệt: printf 'RESULT: done…'                                               ┘
private struct NeedsYouCard: View {
    let item: AgentItem
    let now: Date
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AgentChip(agent: item.agent)
                    Text(item.title).font(DS.Typography.bodyMedium).lineLimit(1)
                    StatusBadge(text: item.place)
                    if let kind = item.dispatch?.kind { StatusBadge(text: kind) }
                    Text(RelativeTime.shortDuration(now.timeIntervalSince(item.updated)))
                        .font(DS.Typography.caption).monospacedDigit().foregroundStyle(.tertiary).fixedSize()
                }
                Text(ask)
                    .font(item.isAsking ? DS.Typography.caption : DS.Typography.monoSmall)
                    .foregroundStyle(DS.Palette.warning)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            OpenTerminalButton(action: onOpen)
                .help(item.dispatch?.window.map { "Mở window tmux \($0)" } ?? "Đưa terminal lên trước")
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Palette.warning.opacity(0.10)))
    }

    /// "Chờ duyệt: <the command>" or, for Codex's question tool, that it asks you something.
    private var ask: String {
        if item.isAsking { return "Đang hỏi bạn một câu" }
        let step = item.session?.steps?.last
        return "Chờ duyệt: " + (step?.target ?? step?.tool ?? item.session?.detail ?? "")
    }
}

/// ● codex  impl · performance-assessment-system/ui · galophy        failed:1   49m
/// Running rows show the current step where ended ones show how they ended; a click opens the steps and answer.
struct AgentRow: View {
    let item: AgentItem
    let now: Date
    let accountNames: [String: String]
    let isExpanded: Bool
    /// Inside a project the place is known: the row names the account instead.
    var showsPlace = true
    /// Set for a row that needs you: a "Mở terminal" button takes the place of its status.
    var onOpen: (() -> Void)?
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            // A dispatch without a hook session has no steps or answer to open.
            Button { if item.session != nil { onToggle() } } label: {
                HStack(spacing: DS.Space.s) {
                    Circle().fill(item.state.color).frame(width: 7, height: 7)
                    AgentChip(agent: item.agent).frame(width: 48, alignment: .leading)
                    (Text(item.title) + Text(subtitle).foregroundStyle(.tertiary))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    trailing.frame(width: 150, alignment: .leading)
                    Text(RelativeTime.shortDuration(now.timeIntervalSince(item.updated)))
                        .monospacedDigit().foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                        .frame(minWidth: 36, alignment: .trailing)
                }
                .font(DS.Typography.caption)
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, item.group == .running ? 7 : 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isExpanded ? DS.Palette.selected : isHovered && item.session != nil ? DS.Palette.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickableCursor()
            .onHover { isHovered = $0 }
            .help(item.session?.answer ?? item.dispatch.map { "\($0.id) · \($0.model)" } ?? item.title)
            if isExpanded, let session = item.session {
                AgentActivity(session: session, now: now).padding(.leading, 24).padding(.bottom, DS.Space.xs)
            }
        }
    }

    /// " · my-notch" after a request; " · galophy" (the account) after a bare dispatch, whose title holds the place.
    private var subtitle: String {
        if !showsPlace { return item.accountName.map { " · \($0)" } ?? "" }
        if item.session == nil { return item.dispatch.map { " · \($0.account)" } ?? "" }
        return item.title.contains(item.place) ? "" : " · \(item.place)"
    }

    /// The step it is on while it runs; how it ended otherwise.
    @ViewBuilder private var trailing: some View {
        if item.group == .needsYou, let onOpen {
            OpenTerminalButton(compact: true, action: onOpen)
        } else if item.group == .needsYou {
            Text(item.isAsking ? "đang hỏi bạn" : "chờ duyệt").foregroundStyle(DS.Palette.warning)
        } else if item.group == .running {
            if let step = item.session?.currentStep {
                Text(step.target ?? step.tool)
                    .font(step.isCommand ? DS.Typography.monoSmall : DS.Typography.caption)
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else {
                Text("đang làm").foregroundStyle(.secondary)
            }
        } else if let outcome = item.outcome {
            Text(outcome).foregroundStyle(item.state.color).lineLimit(1)
        }
    }
}

/// The orange button that takes you to an agent waiting for you.
struct OpenTerminalButton: View {
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Mở terminal")
                .font(.system(size: DS.text(compact ? 11 : 12), weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, compact ? 7 : 10).padding(.vertical, compact ? 3 : 6)
                .background(RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous).fill(DS.Palette.warning))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .clickableCursor()
    }
}
