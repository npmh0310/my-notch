import SwiftUI

/// The Agents tab before the inbox (AgentsView): projects on the left, the picked project's worktree tree
/// on the right, the Factory card above. Kept, unused, in case the tree view comes back.
struct AgentsTreeView: View {
    let tree: [RepoNode]
    /// Email → account name ("tp"), from the AI tab's Claude accounts.
    var accountNames: [String: String] = [:]
    /// ai-worker dispatches, running first; the Factory card hides when there are none.
    var dispatches: [FactoryDispatch] = []
    var maxWorkers = 2
    /// The hook session of a dispatch's worker.
    var sessionOf: (FactoryDispatch) -> AgentSession? = { _ in nil }
    var onFocus: (FactoryDispatch) -> Void = { _ in }

    @State private var selection: RepoNode.ID?
    /// Worktree paths whose agent list the user folded.
    @State private var collapsed: Set<String> = []
    /// Agents opened to show their steps and full answer.
    @State private var expanded: Set<AgentSession.ID> = []

    /// The one picked, else the first with an agent waiting for approval, else the first.
    private var picked: RepoNode? {
        tree.first { $0.id == selection } ?? tree.first { $0.counts[.waiting] != nil } ?? tree.first
    }

    var body: some View {
        VStack(spacing: DS.Space.s) {
            if !dispatches.isEmpty {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    FactoryCard(dispatches: dispatches, maxWorkers: maxWorkers, now: context.date, sessionOf: sessionOf, onFocus: onFocus)
                }
            }
            if tree.isEmpty && !dispatches.isEmpty {
                Spacer(minLength: 0)
            } else {
                sessionsBody
            }
        }
    }

    @ViewBuilder private var sessionsBody: some View {
        if tree.isEmpty {
            EmptyState(symbol: "terminal", title: "Chưa có agent nào chạy",
                       message: "Mở Claude Code hoặc Codex (trong terminal hoặc qua ai-worker). Chưa thấy thì chạy “make hooks” trong repo MyNotch rồi mở lại agent.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .notchCard()
        } else {
            NotchSplit(listWidth: 240) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(tree) { repo in
                        ProjectRow(repo: repo, accountNames: accountNames, isSelected: repo.id == picked?.id) { selection = repo.id }
                    }
                }
            } detail: {
                NotchDetail {
                    // Ages ("7m") move on even when no agent writes anything.
                    if let repo = picked {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            card(repo.main, childCount: repo.children.count, now: context.date) {
                                ForEach(repo.children) { card($0, childCount: 0, now: context.date) { EmptyView() } }
                            }
                        }
                    }
                }
            }
        }
    }

    private func card<Children: View>(_ node: WorktreeNode, childCount: Int, now: Date,
                                      @ViewBuilder children: () -> Children) -> some View {
        WorktreeCard(node: node, childCount: childCount, now: now, accountNames: accountNames, expanded: expanded,
                     isCollapsed: collapsed.contains(node.id), onToggle: { toggle(node.id, in: &collapsed) },
                     onSelect: { toggle($0, in: &expanded) }, children: children)
    }

    private func toggle(_ id: String, in set: inout Set<String>) {
        withAnimation(.easeOut(duration: 0.15)) {
            if set.remove(id) == nil { set.insert(id) }
        }
    }
}

/// my-notch
/// ● 1 chờ  ● 2 chạy  ● 3 xong
/// tp · hoang
private struct ProjectRow: View {
    let repo: RepoNode
    let accountNames: [String: String]
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                Text(repo.name).font(DS.Typography.bodyMedium).lineLimit(1)
                HStack(spacing: DS.Space.s) {
                    ForEach(AgentSession.State.urgency.filter { repo.counts[$0] != nil }, id: \.self) { state in
                        HStack(spacing: 4) {
                            Circle().fill(state.color).frame(width: 6, height: 6)
                            Text("\(repo.counts[state]!) \(state.shortTitle)").monospacedDigit()
                        }
                    }
                }
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                if !repo.accounts.isEmpty {
                    Text(repo.accounts.map { AgentSession.accountName($0, names: accountNames) }.joined(separator: " · "))
                        .font(DS.Typography.caption).foregroundStyle(.tertiary).lineLimit(1)
                        .help(repo.accounts.joined(separator: "\n"))
                }
            }
            .padding(.horizontal, DS.Space.s)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .help(repo.id)
    }
}

/// One checkout: name, branch, its agents, then any worktrees nested under it.
private struct WorktreeCard<Children: View>: View {
    let node: WorktreeNode
    let childCount: Int
    let now: Date
    let accountNames: [String: String]
    let expanded: Set<AgentSession.ID>
    let isCollapsed: Bool
    let onToggle: () -> Void
    let onSelect: (AgentSession.ID) -> Void
    @ViewBuilder let children: Children

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DS.Space.s) {
                    Circle().fill(node.state?.color ?? DS.Palette.idle).frame(width: 7, height: 7)
                    Text(node.name).font(DS.Typography.bodyMedium).lineLimit(1)
                    if node.isMain, node.branch != nil { StatusBadge(text: "primary") }
                }
                if let line = branchLine {
                    Text(line).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 15)
                }
            }
            // A checkout with nothing running fades back, as in Orca.
            .opacity(node.sessions.isEmpty ? 0.55 : 1)
            if !node.sessions.isEmpty {
                Button(action: onToggle) {
                    HStack(spacing: 3) {
                        Text("\(node.sessions.count) agent")
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down").font(.system(size: DS.text(9), weight: .semibold))
                    }
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 15)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clickableCursor()
                if !isCollapsed {
                    ForEach(node.sessions) { session in
                        AgentLine(session: session, now: now, accountNames: accountNames,
                                  isExpanded: expanded.contains(session.id)) { onSelect(session.id) }
                    }
                }
            }
            children
        }
        .padding(DS.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    /// "npmh310/agents-wing", or "master · 3 worktree" on the main checkout.
    private var branchLine: String? {
        let worktrees = childCount > 0 ? "\(childCount) worktree" : nil
        let parts = [node.branch, worktrees].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// ✓ ✳ "Chạy make test…"  tp  opus-5-5  7m
///   ▭ make test 2>&1 | tail -30
/// A click opens its steps and full answer below.
private struct AgentLine: View {
    let session: AgentSession
    let now: Date
    let accountNames: [String: String]
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button(action: onToggle) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: session.state.symbol).foregroundStyle(session.state.color).frame(width: 14)
                        Image(systemName: session.agent == "codex" ? "circle.hexagongrid" : "asterisk")
                            .foregroundStyle(.secondary).frame(width: 12)
                        Text(session.headline).foregroundStyle(.primary).lineLimit(1)
                        Spacer(minLength: DS.Space.xs)
                        if let email = session.account {
                            Text(AgentSession.accountName(email, names: accountNames))
                                .foregroundStyle(.secondary).lineLimit(1).fixedSize().help(email)
                        }
                        if let model = session.shortModel {
                            Text(model).font(DS.Typography.mono).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                        }
                        Text(RelativeTime.shortDuration(now.timeIntervalSince(session.updatedAt)))
                            .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                    secondLine.padding(.leading, 30)
                }
                .font(DS.Typography.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isExpanded ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickableCursor()
            .onHover { isHovered = $0 }
            .help(session.detail ?? session.headline)
            if isExpanded {
                AgentActivity(session: session, now: now).padding(.leading, 24)
            }
        }
    }

    /// The step it is on (orange while it waits for approval), or the first line of its answer.
    @ViewBuilder private var secondLine: some View {
        if let step = session.currentStep {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: step.symbol).frame(width: 12)
                Text(step.target ?? step.tool)
                    .font(step.isCommand ? DS.Typography.monoSmall : DS.Typography.caption)
                    .lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(session.state == .waiting ? DS.Palette.warning : .secondary)
        } else if let answer = session.answer, !isExpanded {
            Text(inlineMarkdown(answer.split(separator: "\n").first.map(String.init) ?? answer))
                .foregroundStyle(.secondary).lineLimit(1)
        } else if session.isBusy {
            Text("Đang suy nghĩ…").foregroundStyle(.secondary)
        }
    }
}

/// FACTORY  1/2 slot
/// ◐ impl  codex:ngph  my-notch/export  2m  chờ duyệt  ↗
/// ✓ review  codex:default  my-notch  12m  pass
/// Running dispatches first; ended ones (last 2 hours) after, at most `limit` rows in all.
private struct FactoryCard: View {
    let dispatches: [FactoryDispatch]
    let maxWorkers: Int
    let now: Date
    let sessionOf: (FactoryDispatch) -> AgentSession?
    let onFocus: (FactoryDispatch) -> Void

    private let limit = 4
    private var liveCount: Int { dispatches.filter(\.isLive).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Space.s) {
                Text("Factory").font(DS.Typography.bodyMedium)
                Text("\(liveCount)/\(maxWorkers) slot").font(DS.Typography.caption).monospacedDigit()
                    .foregroundStyle(liveCount >= maxWorkers ? DS.Palette.warning : .secondary)
                Spacer()
                if dispatches.count > limit {
                    Text("+\(dispatches.count - limit) cũ hơn").font(DS.Typography.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 6)
            ForEach(dispatches.prefix(limit)) { dispatch in
                DispatchLine(dispatch: dispatch, session: sessionOf(dispatch), now: now) { onFocus(dispatch) }
            }
        }
        .padding(DS.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

private struct DispatchLine: View {
    let dispatch: FactoryDispatch
    let session: AgentSession?
    let now: Date
    let onFocus: () -> Void

    @State private var isHovered = false

    private var state: AgentSession.State { dispatch.state(session: session) }
    private var canFocus: Bool { dispatch.isLive && dispatch.window != nil }

    var body: some View {
        Button(action: onFocus) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 14)
                Text(dispatch.kind).font(DS.Typography.mono).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                Text("\(dispatch.agent):\(dispatch.account)").lineLimit(1).fixedSize()
                Text(dispatch.place).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.xs)
                status
                Text(RelativeTime.shortDuration(now.timeIntervalSince(dispatch.startedAt)))
                    .monospacedDigit().foregroundStyle(.tertiary).fixedSize()
                Image(systemName: "arrow.up.forward.square").foregroundStyle(.secondary).opacity(canFocus ? 1 : 0)
            }
            .font(DS.Typography.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovered && canFocus ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canFocus)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .help(canFocus ? "Mở window tmux của \(dispatch.id)" : "\(dispatch.id) · \(dispatch.model)")
    }

    /// chờ duyệt / the step it is on / what it reported / how it ended.
    @ViewBuilder private var status: some View {
        if state == .waiting {
            StatusBadge(text: "chờ duyệt", tint: DS.Palette.warning)
        } else if dispatch.isLive, let outcome = dispatch.outcome {
            Text("báo \(outcome)").foregroundStyle(dispatch.succeeded ? DS.Palette.success : DS.Palette.danger).fixedSize()
        } else if dispatch.isLive, let step = session?.currentStep {
            Text(step.target ?? step.tool).font(step.isCommand ? DS.Typography.monoSmall : DS.Typography.caption)
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, alignment: .trailing)
        } else if dispatch.isLive {
            Text("đang làm").foregroundStyle(.secondary)
        } else {
            Text(dispatch.outcome ?? "—").foregroundStyle(state.color).fixedSize()
        }
    }
}
