import AppKit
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
        wings("collapsed-6-servers", left: .servers(3), rings: rings)
        wings("collapsed-7-pill-no-notch", left: .music(art), rings: rings, size: CGSize(width: 200, height: 25))

        let iTerm = NSWorkspace.shared.icon(forFile: "/Applications/iTerm.app")
        render("toast-copied", width: nil, ToastPill(toast: NotchToast(text: "4. Lỗi delay nút tắt mở màn hình luôn bị chậm", icon: iTerm, badge: "Đã chép")).padding(20), radius: 0, clip: false)
        render("toast-stack", width: nil, ToastPill(toast: NotchToast(text: "4. Lỗi delay nút tắt mở màn hình luôn bị chậm", icon: iTerm, badge: "Thêm #4", isAccent: true)).padding(20), radius: 0, clip: false)
        wings("collapsed-8-stack", left: .stack(4), rings: rings)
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
