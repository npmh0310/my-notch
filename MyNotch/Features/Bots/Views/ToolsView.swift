import SwiftUI

/// Tools: quick tools as a 2 × 2 grid of tiles with their live state, background helpers
/// (claude-mem, the user's bots) as rows below. The picked one's controls are on the right.
struct ToolsView: View {
    let claudeMem: ClaudeMemStore
    let bots: BotsStore
    let agents: AgentsStore
    let keepAwake: KeepAwake
    let colorPicker: ColorPickerTool
    let timer: TimerTool
    let keyboardLock: KeyboardLock
    let copy: (String) -> Void

    private enum Detail: Hashable {
        case timer, keepAwake, colorPicker, keyboardLock
        case claudeMem
        case bot(Bot.ID)
        case agent(AgentSession.ID)
    }

    @State private var detail: Detail?

    private var picked: Detail { detail ?? .timer }

    var body: some View {
        NotchSplit {
            list
        } detail: {
            NotchDetail {
                switch picked {
                case .timer: TimerView(timer: timer)
                case .keepAwake: KeepAwakeView(keepAwake: keepAwake)
                case .colorPicker: ColorPickerView(picker: colorPicker, copy: copy)
                case .keyboardLock: KeyboardLockView(lock: keyboardLock)
                case .claudeMem: ClaudeMemView(store: claudeMem)
                case .bot(let id):
                    if let bot = Bot.all.first(where: { $0.id == id }) { BotDetailView(store: bots, bot: bot) }
                case .agent(let id):
                    if let session = agents.sessions.first(where: { $0.id == id }) { AgentDetailView(session: session) }
                }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            // Live status from the agent hooks (scripts/install-agent-hooks.py); first, since it changes most.
            if !agents.sessions.isEmpty {
                GroupLabel(title: "Agents")
                VStack(spacing: DS.Space.xxs) {
                    ForEach(agents.sessions) { session in
                        BackgroundRow(color: session.state.color, title: session.title, status: session.state.title,
                                      isSelected: picked == .agent(session.id)) { detail = .agent(session.id) }
                    }
                }
                .padding(.bottom, DS.Space.s)
            }
            GroupLabel(title: "Công cụ nhanh")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Grid(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
                    GridRow {
                        ToolTile(symbol: "timer", title: "Hẹn giờ", status: timerStatus(context.date),
                                 isOn: timer.isActive, isSelected: picked == .timer) { detail = .timer }
                        ToolTile(symbol: keepAwake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer", title: "Giữ máy thức",
                                 status: keepAwake.until.flatMap { $0 > context.date ? "Còn \(RelativeTime.shortDuration($0.timeIntervalSince(context.date)))" : nil } ?? "Đang tắt",
                                 isOn: keepAwake.isOn, isSelected: picked == .keepAwake) { detail = .keepAwake }
                    }
                    GridRow {
                        ToolTile(symbol: "eyedropper", title: "Lấy mã màu",
                                 status: colorPicker.recent.first.flatMap { ClipText.colorFormats($0).first } ?? "Chép HEX",
                                 isOn: false, isSelected: picked == .colorPicker) { detail = .colorPicker }
                        ToolTile(symbol: keyboardLock.isOn ? "keyboard.badge.ellipsis" : "keyboard", title: "Khoá bàn phím",
                                 status: keyboardLock.until.map { "Còn \(TimerTool.format(max(0, $0.timeIntervalSince(context.date))))" } ?? "Để lau phím",
                                 isOn: keyboardLock.isOn, isSelected: picked == .keyboardLock) { detail = .keyboardLock }
                    }
                }
            }
            GroupLabel(title: "Chạy nền").padding(.top, DS.Space.s)
            VStack(spacing: DS.Space.xxs) {
                BackgroundRow(color: claudeMem.isInstalled ? claudeMem.assessment.color : DS.Palette.idle,
                              title: "claude-mem", status: claudeMemStatus, isSelected: picked == .claudeMem) { detail = .claudeMem }
                ForEach(Bot.all) { bot in
                    let running = bots.isRunning(bot)
                    BackgroundRow(color: running ? DS.Palette.success : DS.Palette.idle, title: bot.name,
                                  status: BotDetailView.status(bot, running: running, busy: bots.busy.contains(bot.id)),
                                  isSelected: picked == .bot(bot.id)) { detail = .bot(bot.id) }
                }
            }
        }
    }

    private func timerStatus(_ now: Date) -> String {
        guard timer.isActive else { return "Bấm giờ, đếm ngược" }
        return TimerTool.format(timer.shown(at: now)) + (timer.isRunning ? "" : " · dừng")
    }

    private var claudeMemStatus: String {
        guard claudeMem.updatedAt != nil else { return "Đang kiểm tra…" }
        guard claudeMem.isInstalled else { return "Chưa cài" }
        return claudeMem.assessment.title
    }
}

/// A square-ish tile: icon, name, live state. Lit while the tool runs.
private struct ToolTile: View {
    let symbol: String
    let title: String
    let status: String
    let isOn: Bool
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Image(systemName: symbol)
                    .font(.system(size: DS.text(15), weight: .medium))
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    .frame(height: 20)
                Spacer(minLength: 0)
                Text(title).font(DS.Typography.bodyMedium).lineLimit(1)
                Text(status).font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(isOn ? Color.accentColor : .secondary).lineLimit(1)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}

/// claude-mem or a bot: a status dot, the name and one line of state.
private struct BackgroundRow: View {
    let color: Color
    let title: String
    let status: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s) {
                Circle().fill(color).frame(width: 7, height: 7).frame(width: 16)
                Text(title).font(DS.Typography.bodyMedium).lineLimit(1)
                Spacer(minLength: DS.Space.s)
                Text(status).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, DS.Space.s)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}

/// One bot: whether it runs, start/stop, its log, folder and command.
struct BotDetailView: View {
    let store: BotsStore
    let bot: Bot

    private var running: Bool { store.isRunning(bot) }
    private var busy: Bool { store.busy.contains(bot.id) }
    private var hasLog: Bool { FileManager.default.fileExists(atPath: bot.logURL.path) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: bot.name, subtitle: Launcher.abbreviate(bot.path))
            StatusCard(color: running ? DS.Palette.success : DS.Palette.idle,
                       title: running ? "Đang chạy" : "Đã dừng",
                       summary: running
                           ? "Dừng sẽ tắt nó, dù MyNotch hay terminal đã chạy nó."
                           : "Chạy `\(bot.command)` ở nền, không cần giữ cửa sổ terminal.",
                       fix: nil)
            VStack(alignment: .leading, spacing: 0) {
                InfoRow(label: "Lệnh", value: bot.command, monospaced: true)
                InfoRow(label: "Tiến trình", value: processes, copyable: false)
                if hasLog { InfoRow(label: "Log", value: Launcher.abbreviate(bot.logURL.path)) }
            }
            HStack(spacing: DS.Space.s) {
                if running {
                    ActionButton(title: busy ? "Đang dừng…" : "Dừng", symbol: "stop.circle", role: .destructive) {
                        Task { await store.stop(bot) }
                    }
                } else {
                    ActionButton(title: busy ? "Đang chạy…" : "Chạy", symbol: "play.circle") {
                        Task { await store.start(bot) }
                    }
                }
                ActionButton(title: "Log", symbol: "doc.text.magnifyingglass") { Launcher.openURL(bot.logURL) }
                    .disabled(!hasLog)
                    .help(hasLog ? "" : "Có log khi MyNotch chạy bot; chạy bằng terminal thì log nằm trong cửa sổ đó.")
                ActionButton(title: "Finder", symbol: "folder") { Launcher.revealInFinder(bot.path) }
            }
            .disabled(busy)
        }
    }

    private var processes: String {
        guard let pids = store.running[bot.path], !pids.isEmpty else { return "Không chạy" }
        return "pid " + pids.map(String.init).joined(separator: ", ")
    }

    static func status(_ bot: Bot, running: Bool, busy: Bool) -> String {
        if busy { return running ? "Đang dừng…" : "Đang chạy…" }
        return running ? "Đang chạy" : "Đã dừng"
    }
}
