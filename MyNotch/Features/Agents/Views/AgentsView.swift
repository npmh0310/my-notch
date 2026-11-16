import SwiftUI

/// Agents tab, laid out like Orca's sidebar: each repo, its main checkout as a card with the
/// worktrees made from it nested inside, each listing its agents. The picked agent shows on the right.
struct AgentsView: View {
    let tree: [RepoNode]

    @State private var selection: AgentSession.ID?
    /// Repo and worktree paths the user folded.
    @State private var collapsed: Set<String> = []

    private var picked: AgentSession? {
        let all = tree.flatMap(\.worktrees).flatMap(\.sessions)
        return all.first { $0.id == selection } ?? all.first
    }

    var body: some View {
        NotchSplit(listWidth: 340) {
            if tree.isEmpty {
                EmptyState(symbol: "terminal", title: "Chưa có agent nào chạy",
                           message: "Mở Claude Code hoặc Codex (trong Orca hay terminal). Chưa thấy thì chạy “make hooks” trong repo MyNotch rồi mở lại agent.")
            } else {
                // Ages ("7m") move on even when no agent writes anything.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        ForEach(tree) { repo in repoSection(repo, now: context.date) }
                    }
                }
            }
        } detail: {
            NotchDetail {
                if let picked {
                    TimelineView(.periodic(from: .now, by: 30)) { AgentDetailView(session: picked, now: $0.date) }
                }
            }
        }
    }

    private func repoSection(_ repo: RepoNode, now: Date) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button { toggle(repo.id) } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(repo.name).font(DS.Typography.bodyMedium).lineLimit(1)
                    Spacer(minLength: DS.Space.xs)
                    Image(systemName: collapsed.contains(repo.id) ? "chevron.right" : "chevron.down")
                        .font(.system(size: DS.text(10), weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, DS.Space.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickableCursor()
            if !collapsed.contains(repo.id) {
                card(repo.main, childCount: repo.children.count, now: now) {
                    ForEach(repo.children) { card($0, childCount: 0, now: now) { EmptyView() } }
                }
            }
        }
    }

    private func card<Children: View>(_ node: WorktreeNode, childCount: Int, now: Date,
                                      @ViewBuilder children: () -> Children) -> some View {
        WorktreeCard(node: node, childCount: childCount, now: now, selection: picked?.id,
                     isCollapsed: collapsed.contains(node.id), onToggle: { toggle(node.id) },
                     onSelect: { selection = $0 }, children: children)
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            if collapsed.remove(id) == nil { collapsed.insert(id) }
        }
    }
}

/// One checkout: name, branch, its agents, then any worktrees nested under it.
private struct WorktreeCard<Children: View>: View {
    let node: WorktreeNode
    let childCount: Int
    let now: Date
    let selection: AgentSession.ID?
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
                        AgentLine(session: session, now: now, isSelected: session.id == selection) { onSelect(session.id) }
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

/// ✓ ✳ "Chạy make test…"  opus-5-5  7m
private struct AgentLine: View {
    let session: AgentSession
    let now: Date
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: session.state.symbol).foregroundStyle(session.state.color).frame(width: 14)
                Image(systemName: session.agent == "codex" ? "circle.hexagongrid" : "asterisk")
                    .foregroundStyle(.secondary).frame(width: 12)
                Text(session.headline).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: DS.Space.xs)
                if let model = session.shortModel {
                    Text(model).font(DS.Typography.mono).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                }
                Text(RelativeTime.shortDuration(now.timeIntervalSince(session.updatedAt)))
                    .monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            .font(DS.Typography.caption)
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .help(session.detail ?? session.headline)
    }
}
