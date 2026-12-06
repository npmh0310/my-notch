import AppKit
import SwiftUI

/// The Factory window: one NSWindow in this process, sharing the notch's AgentsStore.
/// Its size and place are remembered (setFrameAutosaveName).
@MainActor final class FactoryWindowController {
    static let shared = FactoryWindowController()
    /// Off: the ⤢ button is hidden and the window never opens. Kept, not deleted, in case the bigger view is wanted again.
    static let isEnabled = false
    private var window: NSWindow?

    func show(store: AgentsStore) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Factory"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = .black
            window.minSize = NSSize(width: 900, height: 600)
            let host = NSHostingView(rootView: FactoryView(store: store))
            host.sizingOptions = [] // the window decides its size, not the content
            window.contentView = host
            if !window.setFrameUsingName("MyNotchFactory") { window.center() }
            window.setFrameAutosaveName("MyNotchFactory")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The window's content with its data: reads the store, and loads what the picked project and task need
/// (PLAN.md, the result file, git status, worktrees) every 3 s while it shows.
struct FactoryView: View {
    let store: AgentsStore

    @State private var projectID: ProjectSummary.ID?
    @State private var taskID: String?
    @State private var plan: [PlanTask] = []
    @State private var result: FactoryResult?
    @State private var gitLines: [String] = []
    @State private var cleanup = FactoryCleanup()
    @State private var isClosing = false

    var body: some View {
        let projects = store.projects
        let project = projects.first { $0.id == projectID } ?? projects.first
        let dispatch = PlanTask.picked(plan, id: taskID)?.dispatchID.flatMap { id in store.dispatches.first { $0.id == id } }
        FactoryContent(projects: projects, dispatches: store.dispatches, accountNames: store.accountNames,
                       project: project?.id, task: taskID, plan: plan, result: result, gitLines: gitLines, cleanup: cleanup,
                       isClosing: isClosing,
                       onPickProject: { projectID = $0; taskID = nil; plan = []; result = nil; gitLines = [] },
                       onPickTask: { taskID = $0 },
                       onDecide: store.decide,
                       onOpenTerminal: openTerminal, onCloseWorker: closeWorker, onCopy: Launcher.copy)
            .task(id: "\(project?.id ?? "")|\(dispatch?.id ?? "")") {
                while !Task.isCancelled {
                    await reload(project: project?.id, dispatch: dispatch?.id)
                    try? await Task.sleep(for: .seconds(3))
                }
            }
    }

    private func reload(project: String?, dispatch: String?) async {
        var found: [PlanTask] = []
        var tidy = FactoryCleanup()
        if let project, project.hasPrefix("/") {
            found = PlanTask.parse(markdown: (try? String(contentsOfFile: project + "/.git/ai/PLAN.md", encoding: .utf8)) ?? "")
            let own = store.projects.first { $0.id == project }?.items.compactMap(\.dispatch) ?? []
            tidy = await FactoryCleanup.load(repo: project, project: own, all: store.dispatches)
        }
        if found != plan { plan = found }
        if tidy != cleanup { cleanup = tidy }
        let picked = dispatch.flatMap { id in store.dispatches.first { $0.id == id } }
        let answer = dispatch.flatMap { FactoryResult.load(dispatch: $0, state: AgentsStore.factoryState) }
        var git: [String] = []
        if let worktree = picked?.worktree { git = await FactoryCleanup.gitStatus(worktree) }
        if answer != result { result = answer }
        if git != gitLines { gitLines = git }
    }

    private func openTerminal(_ dispatch: FactoryDispatch) {
        if let item = store.items.first(where: { $0.dispatch?.id == dispatch.id }) { store.openTerminal(for: item) } else { Launcher.activateTerminal() }
    }

    private func closeWorker(_ dispatch: FactoryDispatch) {
        guard !isClosing else { return }
        isClosing = true
        Task {
            let bin = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/ai-worker").path
            _ = try? await ShellRunner.run(bin, arguments: ["close", dispatch.id], timeout: .seconds(30))
            store.refresh()
            isClosing = false
        }
    }
}

/// Layout A: projects on the left; on the right the project's pending approvals, its task table,
/// the picked task's result, and what to tidy.
struct FactoryContent: View {
    let projects: [ProjectSummary]
    let dispatches: [FactoryDispatch]
    var accountNames: [String: String] = [:]
    var project: ProjectSummary.ID?
    var task: String?
    let plan: [PlanTask]
    var result: FactoryResult?
    /// `git status --short` of the picked task's worktree.
    var gitLines: [String] = []
    var cleanup = FactoryCleanup()
    var isClosing = false
    var onPickProject: (ProjectSummary.ID) -> Void = { _ in }
    var onPickTask: (String) -> Void = { _ in }
    var onDecide: (ApprovalRequest, ApprovalRequest.Choice) -> Void = { _, _ in }
    var onOpenTerminal: (FactoryDispatch) -> Void = { _ in }
    var onCloseWorker: (FactoryDispatch) -> Void = { _ in }
    var onCopy: (String) -> Void = { _ in }

    private var picked: ProjectSummary? { projects.first { $0.id == project } ?? projects.first }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(DS.Palette.divider).frame(height: 1)
            HStack(alignment: .top, spacing: DS.Space.m) {
                projectList.frame(width: 260)
                if let picked {
                    VStack(spacing: DS.Space.m) {
                        if !picked.approvals.isEmpty { approvals(picked) }
                        tasks(picked)
                        resultCard(picked)
                        if !cleanup.isEmpty { tidy(picked) }
                    }
                } else {
                    EmptyState(symbol: "terminal", title: "Không có project nào", message: "Chưa thấy agent hay worker nào đang chạy.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(DS.Space.m)
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Title bar

    /// ● Factory                              ● 2 chờ duyệt · 1 chạy · 3 xong
    private var bar: some View {
        let waiting = projects.reduce(0) { $0 + $1.approvals.count }
        return HStack(spacing: DS.Space.s) {
            Text("Factory").font(.system(size: DS.text(13), weight: .bold))
            Spacer()
            if waiting > 0 { Text("● \(waiting) chờ duyệt").foregroundStyle(DS.Palette.warning) }
            Text("· \(projects.reduce(0) { $0 + $1.running.count }) chạy · \(projects.reduce(0) { $0 + $1.finished.count }) xong")
                .foregroundStyle(.secondary)
        }
        .font(DS.Typography.caption)
        // Leaves the traffic lights their room: the title bar is transparent.
        .padding(.leading, 78).padding(.trailing, DS.Space.m)
        .frame(height: 36)
    }

    // MARK: Left

    private var projectList: some View {
        FactoryCard(title: "Projects") {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(projects) { item in
                            ProjectLine(project: item, now: context.date, isSelected: item.id == picked?.id) { onPickProject(item.id) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Right

    private func approvals(_ project: ProjectSummary) -> some View {
        FactoryCard(title: "Chờ duyệt · \(project.name)", trailing: { Text("\(project.approvals.count)").foregroundStyle(DS.Palette.warning) }) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 10) {
                    ForEach(project.approvals) { ApprovalCard(request: $0, account: project.accountName(of: $0), onDecide: onDecide) }
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 200)
        }
    }

    private func tasks(_ project: ProjectSummary) -> some View {
        FactoryCard(title: "Task sống") {
            if plan.isEmpty {
                Text("Chưa có “## Bảng task” trong .git/ai/PLAN.md của project này.")
                    .font(DS.Typography.caption).foregroundStyle(.tertiary).padding(.vertical, DS.Space.s)
            } else {
                TaskRow(cells: ["TASK", "VIỆC", "ACCOUNT", "MODEL", "TRẠNG THÁI"], isHeader: true)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(plan) { row in
                            let shown = row.shown(dispatches: dispatches)
                            let dispatch = row.dispatchID.flatMap { id in dispatches.first { $0.id == id } }
                            TaskRow(cells: [row.id, row.title, row.account.nilIfEmpty ?? dispatch?.account ?? "",
                                            row.model.nilIfEmpty ?? dispatch?.model.nilIfEmpty ?? "mặc định", shown.text],
                                    tone: shown.tone, isSelected: row.id == PlanTask.picked(plan, id: task)?.id) { onPickTask(row.id) }
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: CGFloat(plan.count) * 30 + 2)
            }
        }
    }

    private func resultCard(_ project: ProjectSummary) -> some View {
        let row = PlanTask.picked(plan, id: task)
        let dispatch = row?.dispatchID.flatMap { id in dispatches.first { $0.id == id } }
        let word = result?.word
        return FactoryCard(title: "Kết quả \(row?.id ?? "")", word: word, trailing: {
            if dispatch != nil {
                Text("git: " + (gitLines.isEmpty ? "sạch" : gitLines.prefix(2).joined(separator: ", ") + (gitLines.count > 2 ? " +\(gitLines.count - 2)" : "")))
                    .font(DS.Typography.monoSmall).lineLimit(1).truncationMode(.middle)
            }
        }) {
            if let dispatch {
                ResultLines(result: result, isLive: dispatch.isLive)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    FactoryButton(title: "Mở terminal") { onOpenTerminal(dispatch) }
                    if dispatch.isLive {
                        FactoryButton(title: isClosing ? "Đang đóng…" : "Đóng worker", tint: DS.Palette.danger) { onCloseWorker(dispatch) }
                    }
                    FactoryButton(title: "Copy lệnh retry", subtle: true) { onCopy(dispatch.retryCommand) }
                }
            } else {
                Text(row == nil ? "Chọn một task để xem kết quả." : "Task này chưa giao cho worker.")
                    .font(DS.Typography.caption).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// ⚠ Worktree thừa factory-e2e · 0 thay đổi                    [Copy lệnh dọn]
    private func tidy(_ project: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(cleanup.strays.prefix(3)) { stray in
                tidyRow {
                    Text("Worktree thừa ") + Text(stray.name).font(DS.Typography.monoSmall)
                        + Text(" · " + (stray.changes.map { "\($0) thay đổi" } ?? "…")).foregroundStyle(.secondary)
                } action: { onCopy(stray.removeCommand(repo: project.id)) }
            }
            ForEach(cleanup.unclosed.prefix(3)) { dispatch in
                tidyRow {
                    Text("Worker ") + Text(dispatch.id).font(DS.Typography.monoSmall)
                        + Text(" · \(dispatch.kind) · \(dispatch.outcome ?? "xong") · chưa đóng").foregroundStyle(.secondary)
                } action: { onCopy("ai-worker close \(dispatch.id)") }
            }
            let more = max(0, cleanup.strays.count - 3) + max(0, cleanup.unclosed.count - 3)
            if more > 0 { Text("+\(more) mục nữa").font(DS.Typography.caption).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Palette.warning.opacity(0.10)))
    }

    private func tidyRow(@ViewBuilder _ text: () -> Text, action: @escaping () -> Void) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(DS.Palette.warning)
            text().font(DS.Typography.caption).lineLimit(1)
            Spacer(minLength: 0)
            FactoryButton(title: "Copy lệnh dọn", subtle: true, action: action)
        }
    }
}

/// A block on the window's black ground: small caps title, a note on the right (the result's word is coloured).
private struct FactoryCard<Trailing: View, Content: View>: View {
    let title: String
    var word: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(title: String, word: String? = nil, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        (self.title, self.word, self.trailing, self.content) = (title, word, trailing(), content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: 4) {
                Text(title.uppercased() + (word == nil ? "" : " · "))
                if let word { Text(word.uppercased()).foregroundStyle(FactoryTone.of(word)) }
                Spacer(minLength: DS.Space.s)
                trailing.foregroundStyle(.secondary)
            }
            .font(.system(size: DS.text(10), weight: .semibold)).tracking(0.8).foregroundStyle(.tertiary)
            content
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(NotchLayout.Ink.surface))
    }
}

extension FactoryCard where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

private enum FactoryTone {
    /// green for what succeeded, red for what failed, grey otherwise.
    static func of(_ word: String) -> Color {
        ["done", "pass"].contains(word.lowercased()) ? DS.Palette.success : word.lowercased().hasPrefix("fail") ? DS.Palette.danger : .secondary
    }
}

/// T3 │ cửa sổ Factory theo mockup │ ha │ sonnet-5-5 │ ● đang chạy
private struct TaskRow: View {
    let cells: [String]
    var tone: PlanTask.Tone = .idle
    var isHeader = false
    var isSelected = false
    var onSelect: () -> Void = {}

    private static let widths: [CGFloat?] = [44, nil, 80, 110, 120]

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: DS.Space.s) {
                ForEach(Array(cells.enumerated()), id: \.offset) { index, text in
                    Text(index == 4 && !isHeader && tone != .idle ? "● " + text : text)
                        .font(font(index)).foregroundStyle(color(index)).lineLimit(1).truncationMode(.tail)
                        .frame(width: Self.widths[index], alignment: .leading)
                        .frame(maxWidth: Self.widths[index] == nil ? .infinity : nil, alignment: .leading)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, isHeader ? 2 : 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isSelected ? DS.Palette.selected : .clear))
            .overlay(alignment: .top) { if !isHeader { Rectangle().fill(DS.Palette.divider).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isHeader)
    }

    private func font(_ index: Int) -> Font {
        if isHeader { return .system(size: DS.text(10), weight: .semibold) }
        return index == 0 || index == 3 ? DS.Typography.monoSmall : DS.Typography.caption
    }

    private func color(_ index: Int) -> some ShapeStyle {
        if isHeader { return AnyShapeStyle(.tertiary) }
        guard index == 4 else { return AnyShapeStyle(.primary) }
        switch tone {
        case .running: return AnyShapeStyle(DS.Palette.accent)
        case .ok: return AnyShapeStyle(DS.Palette.success)
        case .fail: return AnyShapeStyle(DS.Palette.danger)
        case .idle: return AnyShapeStyle(.secondary)
        }
    }
}

/// ISSUES in red (the first two, then "+5 ISSUES"), NOTE in orange, the rest quiet; `code` in blue.
private struct ResultLines: View {
    let result: FactoryResult?
    let isLive: Bool

    var body: some View {
        if let result {
            let issues = result.lines.filter { $0.tag == "ISSUES" }
            let hidden = Set(issues.dropFirst(2).map(\.self))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(result.lines.filter { !hidden.contains($0) }.enumerated()), id: \.offset) { _, line in row(line) }
                if !hidden.isEmpty { row(.init(tag: "", text: "+\(hidden.count) ISSUES")) }
            }
        } else {
            Text(isLive ? "Worker đang chạy, chưa có kết quả." : "Chưa có file kết quả.")
                .font(DS.Typography.caption).foregroundStyle(.tertiary)
        }
    }

    private func row(_ line: FactoryResult.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !line.tag.isEmpty {
                Text(line.tag).font(.system(size: DS.text(11), weight: .semibold)).foregroundStyle(tint(line.tag))
            }
            rich(line.text).font(DS.Typography.caption).foregroundStyle(line.tag.isEmpty ? .secondary : .primary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .overlay(alignment: .top) { Rectangle().fill(DS.Palette.divider).frame(height: 1) }
    }

    private func tint(_ tag: String) -> Color {
        switch tag {
        case "ISSUES": DS.Palette.danger
        case "NOTE": DS.Palette.warning
        default: .secondary
        }
    }

    /// `ai-worker:97` becomes blue monospace.
    private func rich(_ text: String) -> Text {
        text.components(separatedBy: "`").enumerated().reduce(Text("")) { all, part in
            all + (part.offset % 2 == 1 ? Text(part.element).font(DS.Typography.monoSmall).foregroundStyle(DS.Palette.accent) : Text(part.element))
        }
    }
}

private struct FactoryButton: View {
    let title: String
    var tint: Color?
    var subtle = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: DS.text(11), weight: .medium)).foregroundStyle(tint ?? .primary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.map { $0.opacity(0.2) } ?? Color.white.opacity(subtle ? 0.07 : 0.14)))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .clickableCursor()
    }
}
