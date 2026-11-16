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

    /// "chờ" in a project's "● 1 chờ  ● 2 chạy" line.
    var shortTitle: String {
        switch self {
        case .idle: "rảnh"
        case .working: "chạy"
        case .waiting: "chờ"
        case .done: "xong"
        case .error: "lỗi"
        }
    }

    /// Most urgent first, as `AgentSession.ordered` sorts.
    static let urgency: [Self] = [.waiting, .error, .working, .done, .idle]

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

extension AgentSession {
    /// The newest step is "now" while the agent is still at it; otherwise everything is history.
    var isBusy: Bool { state == .working || state == .waiting }
    /// The step in progress (orange when it waits for approval).
    var currentStep: Step? { isBusy ? steps?.last : nil }
    /// The final answer once done; for an error, what went wrong.
    var answer: String? { result ?? (state == .done || state == .error ? detail : nil) }
}

/// Replies are Markdown; inline marks (bold, `code`) render, line breaks stay.
func inlineMarkdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

/// What an agent did under its row in the tree: the steps before the current one, then its full answer.
struct AgentActivity: View {
    let session: AgentSession
    let now: Date

    private var history: [AgentSession.Step] {
        let steps = session.steps ?? []
        return Array((session.isBusy ? steps.dropLast() : steps[...]).reversed())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if !history.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    GroupLabel(title: "Đã làm", count: history.count)
                    ForEach(Array(history.enumerated()), id: \.offset) { _, step in StepLine(step: step, now: now) }
                }
            }
            if let text = session.answer {
                Text(inlineMarkdown(text))
                    .font(DS.Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(DS.Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                    .textSelection(.enabled)
            }
        }
    }
}

/// ✎ Login.swift · 3m
struct StepLine: View {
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
