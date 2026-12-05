import AppKit
import Defaults
import SwiftUI
import XCTest
@testable import MyNotch

/// Renders every notch layout case to PNG for review. Skipped unless SNAPSHOT_DIR is set:
/// `TEST_RUNNER_SNAPSHOT_DIR=/path make test`.
nonisolated final class LayoutSnapshotTests: XCTestCase {
    @MainActor func testRenderCases() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else {
            throw XCTSkip("SNAPSHOT_DIR not set")
        }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let notch = CGSize(width: 185, height: 32)
        let spotify = SpotifyStore()
        let meetings = MeetingStore()
        let art = Self.sampleImage(CGSize(width: 300, height: 300))
        let now = Date()
        let track = SpotifyStore.Track(id: "1", title: "Với Anh, Em Vẫn Là Cô Bé", artist: "Hồ Quỳnh Hương", album: "",
                                       duration: 258, isPlaying: true, position: 47, positionDate: now)
        var long = track
        long.title = "Một bài hát có cái tên rất là dài để xem chữ có bị cắt gọn gàng hay không nhé"
        long.isPlaying = false
        func render(_ name: String, width: CGFloat?, _ view: some View, radius: CGFloat = NotchLayout.radius,
                    ear: CGFloat = 0, clip: Bool = true) {
            // NotchRootView clips itself; everything else gets the notch outline here.
            let content = view
                .padding(width == nil ? 0 : NotchLayout.padding)
                .frame(width: width)
                .background(clip ? Color.black : .clear)
                .clipShape(NotchShape(topRadius: clip ? ear : 0, bottomRadius: clip ? radius : 0))
                .fixedSize()
                .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return XCTFail(name) }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        }

        let todos = TodoStore()
        func media(_ name: String, _ status: SpotifyStore.Status, _ track: SpotifyStore.Track?, artwork: NSImage? = nil,
                   denied: Bool = false) {
            render(name, width: NotchLayout.width, MediaView.layout(
                nowPlaying: NowPlayingCard(source: "Spotify", controls: spotify, store: spotify, status: status, track: track,
                                           artwork: artwork, automationDenied: denied),
                todos: TodoCard(store: todos))
                .frame(height: NotchLayout.bodyHeight))
        }
        media("media-1-playing", .playing, track, artwork: art)
        media("media-2-paused-long", .playing, long)
        media("media-3-denied", .playing, track, artwork: art, denied: true)
        media("media-4-notrunning", .notRunning, nil)
        media("media-5-notinstalled", .notInstalled, nil)
        media("media-6-idle", .idle, nil)
        render("media-7-youtube", width: NotchLayout.width, MediaView.layout(
            nowPlaying: NowPlayingCard(source: "YouTube", controls: spotify, store: spotify, status: .playing, track: long,
                                       artwork: Self.sampleImage(CGSize(width: 480, height: 270)), automationDenied: false, wideArtwork: true),
            todos: TodoCard(store: todos))
            .frame(height: NotchLayout.bodyHeight))

        let reminderSuiteName = "MyNotchCalendarSnapshots-\(UUID().uuidString)"
        let reminderSuite = try XCTUnwrap(UserDefaults(suiteName: reminderSuiteName))
        defer { reminderSuite.removePersistentDomain(forName: reminderSuiteName) }
        let reminderKey = Defaults.Key<[CalendarReminder]>("reminders", default: [], suite: reminderSuite)
        let calendarDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 19))!
        render("calendar-six-weeks", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
               CalendarCard(date: calendarDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))

        let leapDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2023, month: 3, day: 22))!
        render("calendar-leap-month", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
               CalendarCard(date: leapDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))

        Defaults[reminderKey] = [
            CalendarReminder(text: "Gửi bản thiết kế cho khách hàng", date: calendarDate.addingTimeInterval(9 * 3600)),
            CalendarReminder(text: "Đặt lịch khám", date: calendarDate.addingTimeInterval(15 * 3600)),
            CalendarReminder(text: "Đọc tài liệu", date: calendarDate.addingTimeInterval(8 * 3600), isDone: true)
        ]
        render("calendar-reminders", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
               CalendarCard(date: calendarDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))

        let vegetarianDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 23))!
        render("calendar-vegetarian", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
               CalendarCard(date: vegetarianDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))

        // Process-only override: stress larger text without changing the user's saved setting.
        do {
            let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
            var largeText = arguments
            largeText["textSize"] = TextSize.large.rawValue
            UserDefaults.standard.setVolatileDomain(largeText, forName: UserDefaults.argumentDomain)
            XCTAssertEqual(Defaults[.textSize], .large)
            render("calendar-vegetarian-large-text", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
                   CalendarCard(date: vegetarianDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))
            render("calendar-reminders-large-text", width: NotchLayout.bodyWidth + 2 * NotchLayout.padding,
                   CalendarCard(date: calendarDate, remindersKey: reminderKey).frame(height: NotchLayout.bodyHeight))
        }

        // The whole open notch per tab: header and body must not move between tabs.
        let model = NotchModel()
        model.notchSize = notch
        model.mode = .expanded
        let dev = AppState()
        let shellDraw = DrawController()
        for tab in NotchTab.allCases {
            model.tab = tab
            render("shell-\(tab.rawValue)", width: nil, NotchRootView(model: model, dev: dev, draw: shellDraw, spotify: spotify, youtube: YouTubeStore(),
                                                                    meetings: meetings, todos: todos, shelf: ShelfStore(), downloads: DownloadsWatcher(), clipboard: ClipboardStore(), notes: NotesStore(), pasteStack: PasteStack(), keepAwake: KeepAwake(), colorPicker: ColorPickerTool(), timer: TimerTool(), keyboardLock: KeyboardLock(), onPasteClip: { _ in },
                                                                    onOpenPeek: {}, onClose: {}),
                   radius: 0, clip: false)
        }

        let rings = MenuBarRenderer.image(style: .rings, items: [
            MenuBarUsage(label: "T", windows: [0.3, 0.6], level: .normal, isStale: false),
            MenuBarUsage(label: "C", windows: [0.9, 0.95], level: .limit, isStale: false),
        ])
        func wings(_ name: String, left: NotchWings.Left?, rings: NSImage?, size: CGSize = notch) {
            render(name, width: nil, NotchWings(notchSize: size, left: left, rings: rings)
                .padding(.horizontal, NotchLayout.collapsedEar),
                   radius: size.height / 3, ear: NotchLayout.collapsedEar)
        }
        wings("collapsed-1-none", left: nil, rings: nil)
        wings("collapsed-2-rings", left: nil, rings: rings)
        wings("collapsed-3-music", left: .music(art), rings: rings)
        wings("collapsed-4-music-loading", left: .music(nil), rings: nil)
        wings("collapsed-5-meeting", left: .meeting("5p"), rings: rings)
        wings("collapsed-6-device", left: .device(ConnectedDevice(name: "AirPods", kind: "Headphones", battery: "T 80% · P 75%", percent: 75)), rings: rings)
        wings("collapsed-7-pill-no-notch", left: .music(art), rings: rings, size: CGSize(width: 200, height: 25))

        let iTerm = NSWorkspace.shared.icon(forFile: "/Applications/iTerm.app")
        render("toast-copied", width: nil, ToastPill(toast: NotchToast(text: "4. Lỗi delay nút tắt mở màn hình luôn bị chậm", icon: iTerm, badge: "Đã chép")).padding(20), radius: 0, clip: false)
        render("toast-stack", width: nil, ToastPill(toast: NotchToast(text: "4. Lỗi delay nút tắt mở màn hình luôn bị chậm", icon: iTerm, badge: "Thêm #4", isAccent: true)).padding(20), radius: 0, clip: false)
        wings("collapsed-8-stack", left: .stack(4), rings: rings)
        wings("collapsed-9-agents", left: .agents(2), rings: rings)
        func agent(_ id: String, _ state: AgentSession.State, _ cwd: String, _ prompt: String, _ model: String, agent: String = "claude",
                   account: String = "tp@example.com", minutes: Double) -> AgentSession {
            let at = Date.now.timeIntervalSince1970 - minutes * 60
            return AgentSession(agent: agent, session: id, cwd: cwd, state: state, prompt: prompt, pid: 1, orca: true,
                                updated: at, model: model, steps: [
                                    .init(tool: "Grep", target: "onUpdate", at: at - 240),
                                    .init(tool: "Read", target: "ClaudeMemStore.swift", at: at - 200),
                                    .init(tool: "Edit", target: "NotchRootView.swift", at: at - 120),
                                    .init(tool: "Bash", target: "make test 2>&1 | tail -30", at: at),
                                ], account: account)
        }
        let repo = "/w/my-notch", orca = "/orca/my-notch"
        var answered = agent("a", .done, "\(orca)/agents-wing", "NotchWings: chấm cam khi agent chờ duyệt", "claude-opus-5-5", minutes: 11)
        answered.result = "Đã thêm chấm cam khi có agent chờ duyệt.\n`make test` qua."
        let tree = RepoNode.build(sessions: [
            answered,
            agent("b", .waiting, "\(orca)/agents-wing", "Chạy make test và báo kết quả ngắn gọn", "claude-opus-5-5", minutes: 7),
            agent("c", .done, "\(orca)/hook-selftest", "Add agent hook self-test", "gpt-6.1", agent: "codex", account: "hoang@example.com", minutes: 12),
            agent("d", .working, "\(orca)/agents-notify", "Thông báo khi agent chờ duyệt hoặc xong", "claude-opus-5-5", minutes: 1),
            agent("f", .done, "/w/my-madison", "Sửa lỗi đăng nhập", "claude-sonnet-5-5", account: "hoang@example.com", minutes: 30),
        ], worktrees: [[GitWorktree(path: repo, branch: "master", isMain: true)]
            + ["agents-wing", "hook-selftest", "agents-notify"].map { GitWorktree(path: "\(orca)/\($0)", branch: "npmh310/\($0)", isMain: false) }])
        render("agents-tree", width: NotchLayout.bodyWidth, AgentsView(tree: tree, accountNames: ["tp@example.com": "tp"]).frame(height: NotchLayout.bodyHeight))
        var finished = agent("e", .done, "\(orca)/agents-notify", "Thông báo khi agent chờ duyệt hoặc xong", "claude-opus-5-5", minutes: 3)
        finished.result = "Đã thêm thông báo macOS khi một agent chuyển sang **chờ duyệt** hoặc **xong**.\n`make test` qua: 103 test đạt, 0 lỗi. Chưa commit."
        render("agents-done", width: 340, AgentActivity(session: finished, now: .now).padding(16))
        render("peek", width: 260, PeekView(image: Self.sampleImage(CGSize(width: 1600, height: 1000)), onOpen: {}, onDismiss: {}))
        let draw = DrawController()
        render("draw-empty", width: NotchLayout.bodyWidth,
               DrawView(editor: draw.editor, actions: draw).frame(height: NotchLayout.bodyHeight))
        let loaded = DrawController()
        try loaded.editor.load(Self.sampleImage(CGSize(width: 1600, height: 1000)))
        loaded.editor.tool = .text
        render("draw-image-text-tool", width: NotchLayout.bodyWidth,
               DrawView(editor: loaded.editor, actions: loaded).frame(height: NotchLayout.bodyHeight))
    }

    @MainActor private static func sampleImage(_ size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemIndigo, .systemTeal])?.draw(in: rect, angle: 35)
            return true
        }
    }
}
