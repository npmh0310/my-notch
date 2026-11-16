import SwiftUI

extension AgentSession.State {
    var title: String {
        switch self {
        case .idle: "Đang rảnh"
        case .working: "Đang chạy"
        case .waiting: "Chờ bạn duyệt"
        case .done: "Xong"
        case .error: "Lỗi"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "circle"
        case .working: "ellipsis.circle.fill"
        case .waiting: "exclamationmark.circle.fill"
        case .done: "checkmark.circle.fill"
        case .error: "xmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .idle: DS.Palette.idle
        case .working: DS.Palette.accent
        case .waiting: DS.Palette.warning
        case .done: DS.Palette.success
        case .error: DS.Palette.danger
        }
    }
}

extension AgentSession.Step {
    /// Claude and Codex name their tools differently; group them by what they do.
    var symbol: String {
        let tool = tool.lowercased()
        if ["bash", "shell", "exec"].contains(where: tool.contains) { return "terminal" }
        if ["edit", "write", "patch"].contains(where: tool.contains) { return "pencil" }
        if ["grep", "glob", "search", "find"].contains(where: tool.contains) { return "magnifyingglass" }
        if tool.contains("read") { return "doc.text" }
        if tool.contains("web") || tool.contains("fetch") { return "globe" }
        if tool.contains("task") || tool.contains("agent") { return "person.2" }
        return "wrench"
    }

    /// Commands are code, so they get the monospaced face; file names and patterns don't.
    var isCommand: Bool { symbol == "terminal" }
}

/// What one agent is doing: the request, the step it is on (or its answer), and what it did before.
struct AgentDetailView: View {
    let session: AgentSession
    let now: Date

    private var steps: [AgentSession.Step] { session.steps ?? [] }
    /// The newest step is "now" while the agent is still at it; otherwise everything is history.
    private var isBusy: Bool { session.state == .working || session.state == .waiting }
    private var history: [AgentSession.Step] { Array((isBusy ? steps.dropLast() : steps[...]).reversed()) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.xs) {
                    Circle().fill(session.state.color).frame(width: 7, height: 7)
                    Text("\(session.state.title) · \(session.title)")
                }
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                Text(session.prompt ?? "Chưa có yêu cầu")
                    .font(DS.Typography.title)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            current
            if !history.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    GroupLabel(title: "Đã làm", count: history.count)
                    ForEach(Array(history.enumerated()), id: \.offset) { _, step in StepLine(step: step, now: now) }
                }
            }
        }
    }

    /// The step in progress (orange when it waits for approval), or the final answer once done.
    @ViewBuilder private var current: some View {
        if isBusy, let step = steps.last {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(session.state == .waiting ? (session.orca ? "Chờ bạn duyệt trong Orca" : "Chờ bạn duyệt") : "Đang làm")
                    .font(DS.Typography.caption)
                    .foregroundStyle(session.state == .waiting ? DS.Palette.warning : .secondary)
                StepLine(step: step, now: now, isCurrent: true)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
        } else if let text = session.result ?? (session.state == .done || session.state == .error ? session.detail : nil) {
            // Replies are Markdown; inline marks (bold, `code`) render, line breaks stay.
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                 ?? AttributedString(text))
                .font(DS.Typography.body)
                .lineLimit(12)
                .fixedSize(horizontal: false, vertical: true)
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                .textSelection(.enabled)
        } else if isBusy {
            Text("Đang suy nghĩ…").font(DS.Typography.body).foregroundStyle(.secondary)
        }
    }
}

/// ✎ Login.swift · 3m
private struct StepLine: View {
    let step: AgentSession.Step
    let now: Date
    var isCurrent = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Image(systemName: step.symbol)
                .font(.system(size: DS.text(11), weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(step.target ?? step.tool)
                .font(step.isCommand ? DS.Typography.monoSmall : DS.Typography.body)
                .lineLimit(isCurrent ? 3 : 1)
                .truncationMode(.middle)
            Spacer(minLength: DS.Space.s)
            Text(RelativeTime.shortDuration(now.timeIntervalSince(Date(timeIntervalSince1970: step.at))))
                .font(DS.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, isCurrent ? 0 : 5)
        .padding(.horizontal, isCurrent ? 0 : DS.Space.s)
        .help("\(step.tool) · \(step.target ?? "")")
    }
}
