import SwiftUI

/// Agents tab, project first: repos on the left (the one needing you on top), the picked repo on the right with
/// its numbers (uncommitted diff, task table, last gate, factory slots), who hands work to which account, and its agents.
struct AgentsView: View {
    let projects: [ProjectSummary]
    /// ai-worker dispatches holding a slot, and the limit.
    var liveDispatches = 0
    var maxWorkers = 2
    /// Profile folder → the most used quota window (0…1), from the AI tab.
    var quota: [String: Double] = [:]
    var accountNames: [String: String] = [:]
    var onOpen: (AgentItem) -> Void = { _ in }
    var onDecide: (ApprovalRequest, ApprovalRequest.Choice) -> Void = { _, _ in }
    /// Opens the Factory window; the ⤢ button shows only when set.
    var onOpenFactory: (() -> Void)?

    @State private var selection: ProjectSummary.ID?
    @State private var expanded: Set<AgentItem.ID> = []

    /// The one picked, else the first (the list puts the repo needing you first).
    private var picked: ProjectSummary? { projects.first { $0.id == selection } ?? projects.first }

    var body: some View {
        if projects.isEmpty {
            EmptyState(symbol: "terminal", title: "Không có agent nào đang chạy",
                       message: "Mở Claude Code hoặc Codex, hoặc giao việc bằng ai-worker. Chưa thấy thì chạy “make hooks” trong repo MyNotch.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .notchCard()
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                NotchSplit(listWidth: 220) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(projects.count) PROJECT")
                            .font(.system(size: DS.text(11), weight: .semibold)).tracking(0.4).foregroundStyle(.tertiary)
                            .padding(.horizontal, DS.Space.s).padding(.bottom, DS.Space.xxs)
                        ForEach(projects) { project in
                            ProjectLine(project: project, now: context.date, isSelected: project.id == picked?.id) {
                                selection = project.id
                            }
                        }
                    }
                } detail: {
                    NotchDetail {
                        if let project = picked { detail(project, now: context.date) }
                    }
                }
            }
        }
    }

    private func detail(_ project: ProjectSummary, now: Date) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Text(project.name).font(DS.Typography.title).lineLimit(1)
                if let branch = project.git?.branch { Text(branch).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                if project.id.hasPrefix("/") {
                    Text(Launcher.abbreviate(project.id)).font(DS.Typography.caption).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                }
                if let onOpenFactory {
                    Button(action: onOpenFactory) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: DS.text(11), weight: .semibold))
                            .foregroundStyle(.secondary).padding(4)
                    }
                    .buttonStyle(.plain).clickableCursor().help("Mở cửa sổ Factory")
                }
            }
            ForEach(project.approvals) { ApprovalCard(request: $0, account: project.accountName(of: $0), onDecide: onDecide) }
            HStack(spacing: 6) {
                Fact(title: "Chưa commit") {
                    if let diff = project.git?.diff {
                        Text("+\(diff.added)").foregroundStyle(DS.Palette.success) + Text(" −\(diff.removed)").foregroundStyle(DS.Palette.danger)
                            + Text(" · \(diff.files) file").foregroundStyle(.tertiary)
                    } else {
                        Text(project.git == nil ? "—" : "sạch").foregroundStyle(.secondary)
                    }
                }
                Fact(title: "Bảng task") {
                    if let plan = project.files?.plan { Text("\(plan.done)/\(plan.total)") } else { Text("—").foregroundStyle(.secondary) }
                }
                Fact(title: "Gate gần nhất") {
                    if let gate = project.files?.gate {
                        Text(gate.passed ? "PASS" : "FAIL").foregroundStyle(gate.passed ? DS.Palette.success : DS.Palette.danger)
                            + Text(" · \(RelativeTime.shortDuration(now.timeIntervalSince(gate.at)))").foregroundStyle(.tertiary)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                Fact(title: "Slot factory") {
                    Text("\(liveDispatches)/\(maxWorkers)").foregroundStyle(liveDispatches >= maxWorkers ? DS.Palette.warning : .primary)
                }
            }
            if !project.workers.isEmpty {
                Label2(text: "Luồng")
                FlowView(project: project, now: now, quota: quota)
            }
            Label2(text: "Agent")
            VStack(spacing: 0) {
                ForEach(project.items) { item in
                    AgentRow(item: item, now: now, accountNames: accountNames, isExpanded: expanded.contains(item.id),
                             showsPlace: false, onOpen: item.group == .needsYou ? { onOpen(item) } : nil) {
                        withAnimation(.easeOut(duration: 0.15)) {
                            if expanded.remove(item.id) == nil { expanded.insert(item.id) }
                        }
                    }
                }
            }
        }
    }
}

/// Orange (red when dangerous) card: who asks, the command it wants to run, why it stopped, and the buttons.
struct ApprovalCard: View {
    let request: ApprovalRequest
    /// The asking agent's account name ("ngph"), when known.
    var account: String?
    let onDecide: (ApprovalRequest, ApprovalRequest.Choice) -> Void

    private static let titles: [ApprovalRequest.Choice: String] = [.allow: "Cho phép", .deny: "Từ chối", .always: "Luôn cho phép"]

    var body: some View {
        let danger = request.level == .danger
        let tint = danger ? DS.Palette.danger : DS.Palette.warning
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(danger ? "NGUY HIỂM" : "LỆNH LẠ")
                    .font(.system(size: DS.text(10), weight: .bold)).tracking(0.4)
                    .foregroundStyle(tint)
                Text([request.agent, account].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: DS.text(11), weight: .semibold)).lineLimit(1).fixedSize()
                Text(request.reason).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(request.command)
                .font(.system(size: DS.text(11.5), design: .monospaced)).lineLimit(3).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(request.choices, id: \.self) { choice in button(choice) }
            }
        }
        .padding(DS.Space.s)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.5)))
    }

    private func button(_ choice: ApprovalRequest.Choice) -> some View {
        let primary = choice == .allow
        return Button { onDecide(request, choice) } label: {
            Text(Self.titles[choice]!)
                .font(.system(size: DS.text(11), weight: .semibold))
                .foregroundStyle(primary ? Color.black : .primary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(primary ? DS.Palette.warning : Color.white.opacity(0.1)))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .clickableCursor()
    }
}

/// LUỒNG, AGENT
private struct Label2: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: DS.text(11), weight: .semibold)).tracking(0.4).foregroundStyle(.tertiary)
            .padding(.top, DS.Space.xxs)
    }
}

/// Chưa commit
/// +454 −6 · 6 file
private struct Fact<Value: View>: View {
    let title: String
    @ViewBuilder let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: DS.text(10.5))).foregroundStyle(.tertiary)
            value.font(.system(size: DS.text(12), weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

/// ● my-notch                      now
///   1 cần bạn  1 chạy  hieu → default
struct ProjectLine: View {
    let project: ProjectSummary
    let now: Date
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(project.state.color).frame(width: 7, height: 7)
                    Text(project.name).font(DS.Typography.bodyMedium).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: DS.Space.xs)
                    Text(RelativeTime.shortDuration(now.timeIntervalSince(project.updated)))
                        .font(DS.Typography.caption).monospacedDigit().foregroundStyle(.tertiary)
                }
                summary.font(.system(size: DS.text(11))).lineLimit(1).padding(.leading, 13)
            }
            .padding(.horizontal, DS.Space.s).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .help(project.id)
    }

    /// "1 cần bạn  1 chạy  hieu → default", "1 lỗi  3 xong".
    private var summary: Text {
        let failed = project.finished.filter { $0.state == .error }.count
        let done = project.finished.count - failed
        var parts: [Text] = []
        if !project.approvals.isEmpty {
            parts.append(Text("\(project.approvals.count) chờ duyệt").foregroundStyle(DS.Palette.warning))
        } else if let asking = project.needsYou.first, project.needsYou.count == 1, asking.isAsking {
            parts.append(Text("đang hỏi bạn").foregroundStyle(DS.Palette.warning))
        } else if !project.needsYou.isEmpty {
            parts.append(Text("\(project.needsYou.count) cần bạn").foregroundStyle(DS.Palette.warning))
        }
        if !project.running.isEmpty { parts.append(Text("\(project.running.count) chạy").foregroundStyle(DS.Palette.accent)) }
        if failed > 0 { parts.append(Text("\(failed) lỗi").foregroundStyle(DS.Palette.danger)) }
        if done > 0, parts.count < 2 { parts.append(Text("\(done) xong").foregroundStyle(DS.Palette.success)) }
        let accounts = accountFlow
        if !accounts.isEmpty { parts.append(Text(accounts).foregroundStyle(.secondary)) }
        return parts.dropFirst().reduce(parts.first ?? Text("")) { $0 + Text("  ") + $1 }
    }

    /// "hieu → default, ngph": the coordinator's account, then its workers'.
    private var accountFlow: String {
        let active = project.items.filter { $0.group != .finished }
        let coordinator = project.coordinator.flatMap(\.accountName)
        let workers = Array(Set(active.filter { $0.dispatch != nil }.compactMap(\.accountName))).sorted()
        switch (coordinator, workers.isEmpty) {
        case (let main?, false): return "\(main) → \(workers.joined(separator: ", "))"
        case (let main?, true): return active.isEmpty ? "" : main
        case (nil, false): return workers.joined(separator: ", ")
        default: return ""
        }
    }
}

/// [claude hieu · 34%] ──▶ [codex default · chờ duyệt · 41%]
///                       └▶ [còn 3 task chưa giao]
private struct FlowView: View {
    let project: ProjectSummary
    let now: Date
    let quota: [String: Double]

    /// Workers that need you or run, then the ones that ended lately: three at most.
    private var shown: [AgentItem] {
        Array(project.workers.filter { $0.group != .finished || now.timeIntervalSince($0.updated) < 2 * 3600 }.prefix(3))
    }

    /// Rows of the task table not dispatched yet.
    private var waiting: Int {
        project.files?.plan?.pending ?? 0
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            if let main = project.coordinator {
                node(main, role: "agent chính" + (main.session?.shortModel.map { " · \($0)" } ?? "")).fixedSize()
            } else {
                Text("không rõ ai giao").font(DS.Typography.caption).foregroundStyle(.tertiary)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.Palette.divider))
            }
            Arrow(isLive: project.workers.contains { $0.group != .finished })
            VStack(alignment: .leading, spacing: 5) {
                ForEach(shown) { worker in
                    // A dispatch-only title already starts with its kind ("review · my-notch/review").
                    let kind = worker.dispatch?.kind ?? ""
                    node(worker, role: worker.title.hasPrefix(kind) ? worker.title : "\(kind) · \(worker.title)")
                }
                if waiting > 0 {
                    Text("còn \(waiting) task chưa giao").font(DS.Typography.caption).foregroundStyle(.tertiary)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.Palette.divider))
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// codex default · chờ duyệt · 41%
    /// mech · E1: kiểm luồng factory
    private func node(_ item: AgentItem, role: String) -> some View {
        let needs = item.group == .needsYou
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                AgentChip(agent: item.agent)
                Text(item.accountName ?? "?").font(.system(size: DS.text(12), weight: .semibold)).lineLimit(1).fixedSize()
                if let status = status(item) {
                    Text("· \(status)").font(DS.Typography.caption).foregroundStyle(item.state.color).lineLimit(1).fixedSize()
                }
                if let used = item.profile.flatMap({ quota[$0] }) {
                    Text("\(Int((used * 100).rounded()))%").font(DS.Typography.caption).monospacedDigit()
                        .foregroundStyle(used >= 0.8 ? DS.Palette.danger : used >= 0.6 ? DS.Palette.warning : Color.secondary)
                        .fixedSize().help("Quota đã dùng (cửa sổ cao nhất)")
                }
            }
            Text(role).font(.system(size: DS.text(11))).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: 250, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(needs ? DS.Palette.warning.opacity(0.14) : Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(needs ? DS.Palette.warning.opacity(0.5) : .clear))
    }

    private func status(_ item: AgentItem) -> String? {
        switch item.group {
        case .needsYou: return item.isAsking ? "đang hỏi" : "chờ duyệt"
        case .running: return "đang làm"
        case .finished: return item.outcome
        }
    }
}

/// ──▶, its dashes moving while a worker runs.
private struct Arrow: View {
    let isLive: Bool

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(isLive ? DS.Palette.accent.opacity(0.8) : DS.Palette.divider).frame(width: 26, height: 2)
            Image(systemName: "arrowtriangle.right.fill").font(.system(size: 7)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
    }
}
