import AppKit
import Defaults
import KeyboardShortcuts
import SwiftUI

@main
enum MyNotchApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = NotchModel()
    private let dev = AppState()
    private let draw = DrawController()
    private let spotify = SpotifyStore()
    private let youtube = YouTubeStore()
    private let meetings = MeetingStore()
    private let todos = TodoStore()
    private let shelf = ShelfStore()
    private let clipboard = ClipboardStore()
    private let notes = NotesStore()
    private let pasteStack = PasteStack()
    private let keepAwake = KeepAwake()
    private let colorPicker = ColorPickerTool()
    private let textGrabber = TextGrabber()
    private let timer = TimerTool()
    private let keyboardLock = KeyboardLock()
    private let systemAlerts = SystemAlerts()
    private let downloads = DownloadsWatcher()
    private var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests use the app as their host; keep it inert (no window, no requests).
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        let root = NotchRootView(model: model, dev: dev, draw: draw, spotify: spotify, youtube: youtube, meetings: meetings, todos: todos,
                                 shelf: shelf, downloads: downloads, clipboard: clipboard, notes: notes, pasteStack: pasteStack,
                                 keepAwake: keepAwake, colorPicker: colorPicker, timer: timer, keyboardLock: keyboardLock,
                                 onPasteClip: { [weak self] clips in self?.pasteClips(clips) },
                                 onOpenPeek: { [weak self] in self?.openPeek() },
                                 onClose: { [weak self] in self?.notch?.collapse() })
        let notch = NotchController(model: model, content: root)
        notch.onExpand = { [weak self] in self?.notchDidExpand() }
        notch.onCollapse = { [weak self] in self?.notchDidCollapse() }
        model.onTabChange = { [weak self] tab in
            guard let self, self.notch?.isExpanded == true else { return }
            tabDidShow(tab)
        }
        notch.canCloseWithEscape = { [weak self] in self?.draw.editor.pending == nil }
        self.notch = notch

        draw.hostWindow = { [weak notch] in notch?.window }
        draw.onNewImage = { [weak notch] in notch?.peek() }

        installMenu()
        timer.onFinish = { [weak self] label in
            self?.notch?.toast(NotchToast(text: "Hết giờ · \(label)", symbol: "bell.fill", badge: "Hẹn giờ", isAccent: true), seconds: 6)
            Notifier.post(id: "mynotch.timer", title: "Hết giờ", body: label)
        }
        systemAlerts.onAlert = { [weak self] text, symbol, badge in
            self?.notch?.toast(NotchToast(text: text, symbol: symbol, badge: badge), seconds: 3)
        }
        systemAlerts.start()
        KeyboardShortcuts.onKeyUp(for: .toggleNotch) { [weak notch] in notch?.toggle() }
        KeyboardShortcuts.onKeyDown(for: .clipboardHistory) { [weak self] in self?.openClipboard() }
        KeyboardShortcuts.onKeyUp(for: .togglePanel) { [weak notch] in notch?.toggle(tab: .ports) }
        for tab in NotchTab.allCases where ![.ports, .projects, .clipboard].contains(tab) {
            KeyboardShortcuts.onKeyUp(for: .openTab(tab)) { [weak notch] in notch?.toggle(tab: tab) }
        }
        KeyboardShortcuts.onKeyUp(for: .pickColor) { [weak self] in self?.colorPicker.pick() }
        KeyboardShortcuts.onKeyUp(for: .grabText) { [weak self] in self?.textGrabber.grab() }
        KeyboardShortcuts.onKeyUp(for: .openProjects) { [weak self] in
            guard let self, let notch = self.notch else { return }
            if notch.isExpanded, model.tab == .projects { return notch.collapse() }
            notch.expand(tab: .projects, focus: true)
        }

        notch.start()
        dev.agents.start()
        // Debug screenshots (`--open`) skip the screenshot folder: reading Desktop asks for
        // permission again after every ad-hoc rebuild, and the prompt closes the notch.
        if !CommandLine.arguments.contains("--open") { draw.start() }
        spotify.start()
        youtube.start()
        meetings.start()
        downloads.onFinished = { [weak self] url in
            if Defaults[.shelfAddsDownloads] { self?.shelf.add([url]) }
        }
        downloads.start()
        clipboard.onCapture = { [weak self] clip in
            guard let self else { return }
            pasteStack.capture(clip)
            if let data = clip.imageData, let image = NSImage(data: data) { draw.offerCopied(image) }
            // Images get the drawing peek instead; the paste stack reports its own count.
            if Defaults[.copiedPill], let text = clip.text, !pasteStack.isOn {
                let line = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                notch.toast(.fromFrontApp(line, badge: "Đã chép"))
            }
        }
        clipboard.start()
        pasteStack.onPasteAll = { [weak self] clips in self?.clipboard.copy(clips) }
        pasteStack.beforePaste = { [weak self] in self?.clipboard.poll() }
        pasteStack.onStatus = { [weak notch] text, badge in
            notch?.toast(.fromFrontApp(text, badge: badge, isAccent: true), seconds: 2.2)
        }
        pasteStack.start()
        colorPicker.onPick = { [weak self] hex in
            self?.clipboard.copyText(hex)
            self?.notch?.toast(NotchToast(text: hex, symbol: "eyedropper", badge: "Đã chép"))
        }
        textGrabber.onGrab = { [weak self] text in
            self?.clipboard.copyText(text)
            self?.notch?.toast(NotchToast(text: text, symbol: "text.viewfinder", badge: "Đã chép"))
        }
        textGrabber.onEmpty = { [weak self] in
            self?.notch?.toast(NotchToast(text: "Không thấy chữ trong vùng chọn", symbol: "text.viewfinder", badge: "OCR"))
        }

        if Defaults[.usageNotifications] { Notifier.requestPermission() }
        // First run of the installed copy: start at login by default (can be turned off in Settings).
        if LoginItem.isInstalled, !Defaults[.didSetUpLoginItem] {
            LoginItem.setEnabled(true)
            Defaults[.didSetUpLoginItem] = true
        }
        dev.startBackgroundRefresh()
        dev.updateMenuBar()

        #if DEBUG
        // `--open media|draw|dev`: open without taking focus, for screenshots.
        if let index = CommandLine.arguments.firstIndex(of: "--open"), index + 1 < CommandLine.arguments.count,
           let tab = NotchTab(rawValue: CommandLine.arguments[index + 1]) {
            notch.expand(tab: tab, focus: false, stay: true)
        }
        #endif
    }

    /// ⌘⇧V: the clipboard tab with its search field focused, remembering the app to paste into.
    private func openClipboard() {
        guard let notch else { return }
        if notch.isExpanded, model.tab == .clipboard { return notch.collapse() }
        clipboard.poll()
        rememberPasteTarget()
        notch.expand(tab: .clipboard, focus: true)
        model.clipboardFocus += 1
    }

    private func rememberPasteTarget() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { model.pasteTarget = front }
    }

    /// ↩ in Clipboard: back to the app that was in front, and paste there.
    private func pasteClips(_ clips: [ClipboardStore.Clip]) {
        clipboard.copy(clips)
        notch?.collapse()
        if !Paster.paste(into: model.pasteTarget) {
            notch?.toast(NotchToast(text: "Cho phép Trợ năng để dán thẳng", symbol: "hand.raised", badge: "Đã chép"), seconds: 2.4)
        }
    }

    private func openPeek() {
        guard let notch else { return }
        draw.openPending()
        notch.expand(tab: .draw, focus: true)
    }

    private func notchDidExpand() {
        rememberPasteTarget()
        clipboard.poll()
        draw.notchDidOpen()
        tabDidShow(model.tab)
    }

    private func notchDidCollapse() {
        draw.notchDidClose()
        dev.show(nil)
    }

    /// Only the visible tab refreshes: Spotify's AppleScript and the calendar query for Music,
    /// the port / project / bot scans for the dev tabs.
    private func tabDidShow(_ tab: NotchTab) {
        dev.show(tab)
        if tab == .media {
            spotify.refresh()
            youtube.refresh()
            meetings.refresh()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        draw.confirmReplacement() ? .terminateNow : .terminateCancel
    }

    // MARK: - Menu
    // Accessory apps have no visible menu bar, but its key equivalents still work while the
    // notch has focus. The drawing commands only apply on the Draw tab.

    private var drawing: Bool { notch?.isExpanded == true && model.tab == .draw }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(closeNotch(_:)): return notch?.isExpanded == true
        case #selector(copy(_:)), #selector(paste(_:)), #selector(undo(_:)), #selector(redo(_:)),
             #selector(copyImage(_:)), #selector(pasteImage(_:)), #selector(openImage(_:)), #selector(saveImage(_:)),
             #selector(clearImage(_:)), #selector(fitImage(_:)), #selector(selectTool(_:)), #selector(showShortcuts(_:)):
            guard drawing else { return false }
            return draw.canPerform(Self.drawAction(for: item.action))
        default:
            return true
        }
    }

    /// The editor action behind a standard command, for validation.
    private static func drawAction(for action: Selector?) -> Selector? {
        switch action {
        case #selector(copy(_:)), #selector(copyImage(_:)): #selector(DrawController.copyImage(_:))
        case #selector(undo(_:)): #selector(DrawController.undoMark(_:))
        case #selector(redo(_:)): #selector(DrawController.redoMark(_:))
        case #selector(saveImage(_:)): #selector(DrawController.saveImage(_:))
        case #selector(clearImage(_:)): #selector(DrawController.clearImage(_:))
        default: action
        }
    }

    // Reached through the responder chain when no text field takes the command.
    @objc func copy(_ sender: Any?) { if drawing { draw.copyImage(sender) } }
    @objc func paste(_ sender: Any?) { if drawing { draw.pasteImage(sender) } }
    @objc func undo(_ sender: Any?) { if drawing { draw.undoMark(sender) } }
    @objc func redo(_ sender: Any?) { if drawing { draw.redoMark(sender) } }
    @objc func copyImage(_ sender: Any?) { if drawing { draw.copyImage(sender) } }
    @objc func pasteImage(_ sender: Any?) { if drawing { draw.pasteImage(sender) } }
    @objc func openImage(_ sender: Any?) { if drawing { draw.openImage(sender) } }
    @objc func saveImage(_ sender: Any?) { if drawing { draw.saveImage(sender) } }
    @objc func clearImage(_ sender: Any?) { if drawing { draw.clearImage(sender) } }
    @objc func fitImage(_ sender: Any?) { if drawing { draw.fitImage(sender) } }
    @objc func showShortcuts(_ sender: Any?) { if drawing { draw.showShortcuts(sender) } }
    @objc func selectTool(_ sender: NSMenuItem) { if drawing { draw.selectTool(sender) } }
    @objc func closeNotch(_ sender: Any?) { notch?.collapse() }

    private func installMenu() {
        let bar = NSMenu()
        NSApplication.shared.mainMenu = bar
        func menu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            bar.addItem(item)
            let submenu = NSMenu(title: name)
            item.submenu = submenu
            return submenu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
                 target: AnyObject? = nil, modifiers: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
        }
        let app = menu("MyNotch")
        add(app, "Thoát MyNotch", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("Tệp")
        add(file, "Mở ảnh…", #selector(openImage(_:)), "o", target: self)
        add(file, "Lưu PNG…", #selector(saveImage(_:)), "s", target: self)
        add(file, "Xóa ảnh khỏi ứng dụng", #selector(clearImage(_:)), "", target: self)
        file.addItem(.separator())
        add(file, "Đóng tai thỏ", #selector(closeNotch(_:)), "w", target: self)

        let edit = menu("Sửa")
        // nil target: a focused text field gets its usual cut/copy/paste/undo first.
        add(edit, "Hoàn tác", #selector(undo(_:)), "z")
        add(edit, "Làm lại", #selector(redo(_:)), "y")
        let alternateRedo = edit.addItem(withTitle: "Làm lại", action: #selector(redo(_:)), keyEquivalent: "Z")
        alternateRedo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        add(edit, "Cắt", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(copy(_:)), "c")
        add(edit, "Dán", #selector(paste(_:)), "v")
        add(edit, "Chọn tất cả", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Dán ảnh", #selector(pasteImage(_:)), "v", target: self, modifiers: [.command, .shift])
        add(edit, "Copy ảnh", #selector(copyImage(_:)), "c", target: self, modifiers: [.command, .shift])

        let tools = menu("Công cụ")
        for (index, tool) in Tool.allCases.enumerated() {
            // ⌥: ⌘1–⌘6 switch the notch's tabs.
            add(tools, tool.title, #selector(selectTool(_:)), String(index + 1), target: self, modifiers: .option)
            tools.items.last?.tag = index
        }
        let view = menu("Xem")
        add(view, "Vừa khung", #selector(fitImage(_:)), "0", target: self)
        let help = menu("Trợ giúp")
        add(help, "Phím tắt vẽ…", #selector(showShortcuts(_:)), "/", target: self)
    }
}
