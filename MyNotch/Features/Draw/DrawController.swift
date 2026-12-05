import AppKit
import Defaults
import Observation
import UniformTypeIdentifiers

/// ScreenMark's actions without its menu bar popover: the notch hosts the editor instead.
/// Watches the screenshot folder and the clipboard for new images.
@Observable
final class DrawController {
    let editor = Editor()
    /// A new screenshot or copied image waiting to be opened. Kept 3 minutes, like ScreenMark.
    private(set) var pendingImage: NSImage?
    /// Called for each new image, so the notch can peek.
    @ObservationIgnored var onNewImage: (() -> Void)?
    /// The window alerts and panels must sit above.
    @ObservationIgnored var hostWindow: () -> NSWindow? = { nil }

    @ObservationIgnored private var screenshotWatcher: ScreenshotWatcher?
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    /// Clipboard count right after the editor copied its own image: not a new image to offer.
    @ObservationIgnored private(set) var ownCopyChange = -1
    @ObservationIgnored private var pendingTimer: Timer?

    func start() {
        // Follows the setting: when off, the screenshot folder isn't even opened.
        settingsTask = Task { [weak self] in
            for await enabled in Defaults.updates(.captureScreenshots) {
                self?.watchScreenshots(enabled)
            }
        }
    }

    private func watchScreenshots(_ enabled: Bool) {
        guard enabled else { screenshotWatcher = nil; return }
        guard screenshotWatcher == nil else { return }
        let watcher = ScreenshotWatcher(directory: ScreenshotWatcher.screenshotDirectory()) { [weak self] url in
            MainActor.assumeIsolated {
                if let image = NSImage(contentsOf: url) { self?.receive(image) }
            }
        }
        if watcher.start() { screenshotWatcher = watcher }
        else { editor.status = "Không thể theo dõi thư mục ảnh chụp · Kiểm tra quyền truy cập" }
    }

    /// An image the user just copied (ClipboardStore reports it; MyNotch's own writes never reach here).
    func offerCopied(_ image: NSImage) {
        guard Defaults[.captureClipboard], NSPasteboard.general.changeCount != ownCopyChange else { return }
        receive(image)
    }

    private func receive(_ image: NSImage) {
        pendingImage = image
        pendingTimer?.invalidate()
        pendingTimer = Timer.scheduledTimer(withTimeInterval: Editor.imageRetentionInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.discardPending() }
        }
        onNewImage?()
    }

    func discardPending() {
        pendingTimer?.invalidate()
        pendingTimer = nil
        pendingImage = nil
    }

    /// Opens the waiting image without a save prompt, replacing the current one (ScreenMark's preview click).
    func openPending() {
        guard let image = pendingImage else { return }
        do {
            try editor.load(image)
            discardPending()
        } catch { report(error) }
    }

    // MARK: - Notch visibility

    func notchDidOpen() { editor.cancelCleanup() }

    func notchDidClose() {
        editor.pending = nil
        editor.scheduleCleanup()
    }

    // MARK: - Actions

    @objc func showShortcuts(_ sender: Any? = nil) {
        let alert = NSAlert()
        alert.messageText = "Phím tắt vẽ"
        alert.informativeText = "⌘Z  Hoàn tác\n⌘Y hoặc ⌘⇧Z  Làm lại\n⌘V  Dán ảnh\n⌘⇧V  Luôn dán ảnh\n⌘C  Copy ảnh (khi không nhập chữ)\n⌘⇧C  Luôn copy ảnh\n⌘O  Mở ảnh\n⌘S  Lưu PNG\n⌥1–6  Chọn công cụ\n⌘1–9  Chuyển tab tai thỏ\nCuộn / chụm hai ngón  Zoom theo con trỏ\nSpace + kéo / nút chuột giữa  Di chuyển ảnh\nShift + cuộn  Di chuyển ảnh\n⌘0  Vừa khung\n⌘W hoặc Esc  Đóng tai thỏ\nEsc  Hủy nét đang kéo"
        _ = runModal(alert.window) { alert.runModal() }
    }

    func report(_ error: Error) {
        let alert = NSAlert(error: error)
        _ = runModal(alert.window) { alert.runModal() }
    }

    /// Runs an alert or panel above the notch. NSSavePanel resets its own level in runModal,
    /// so the notch (above the menu bar) is lowered for the duration instead of raising the panel.
    private func runModal<T>(_ modal: NSWindow, _ run: () -> T) -> T {
        let host = hostWindow()
        let level = host?.level
        host?.level = .floating
        defer { if let level { host?.level = level } }
        modal.level = NSWindow.Level(rawValue: max(modal.level.rawValue, NSWindow.Level.modalPanel.rawValue))
        NSApplication.shared.activate()
        return run()
    }

    /// Asks before unsaved marks are lost. False: the user cancelled.
    func confirmReplacement() -> Bool {
        guard editor.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Lưu ảnh đã đánh dấu?"
        alert.informativeText = "Các nét vẽ chưa lưu sẽ mất nếu bạn bỏ qua."
        alert.addButton(withTitle: "Lưu PNG…")
        alert.addButton(withTitle: "Hủy")
        alert.addButton(withTitle: "Bỏ thay đổi")
        switch runModal(alert.window, { alert.runModal() }) {
        case .alertFirstButtonReturn: return exportPNG()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    @objc func pasteImage(_ sender: Any? = nil) {
        guard let image = NSImage(pasteboard: .general) else {
            editor.status = "Clipboard chưa có ảnh · Chụp bằng ⌃⇧⌘4 rồi dán lại"
            return
        }
        guard confirmReplacement() else { return }
        do {
            try editor.load(image)
            discardPending()
        } catch { report(error) }
    }

    @objc func openImage(_ sender: Any? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .bmp, .gif]
        panel.allowsMultipleSelection = false
        panel.message = "Chọn một ảnh để đánh dấu"
        guard runModal(panel, { panel.runModal() }) == .OK, let url = panel.url else { return }
        guard let image = NSImage(contentsOf: url) else {
            report(EditorError.message("Không đọc được ảnh đã chọn. Hãy thử một ảnh khác."))
            return
        }
        guard confirmReplacement() else { return }
        do { try editor.load(image) } catch { report(error) }
    }

    @objc func copyImage(_ sender: Any? = nil) {
        do {
            let data = try editor.png()
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setData(data, forType: .png) else {
                throw EditorError.message("Không thể copy ảnh vào clipboard. Hãy thử lưu PNG.")
            }
            // Our own copy is not a new image to peek at.
            ownCopyChange = NSPasteboard.general.changeCount
            editor.didCopy()
        } catch { report(error) }
    }

    @objc func saveImage(_ sender: Any? = nil) { _ = exportPNG() }

    @objc func clearImage(_ sender: Any? = nil) {
        discardPending()
        editor.clearImage()
    }

    @discardableResult
    private func exportPNG() -> Bool {
        guard editor.image != nil else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "ScreenMark.png"
        panel.message = "Lưu ảnh và nét vẽ thành PNG ở kích thước gốc"
        guard runModal(panel, { panel.runModal() }) == .OK, let url = panel.url else { return false }
        do {
            try editor.png().write(to: url, options: .atomic)
            editor.didSave()
            return true
        } catch {
            report(error)
            return false
        }
    }

    @objc func undoMark(_ sender: Any? = nil) { editor.undo() }
    @objc func redoMark(_ sender: Any? = nil) { editor.redo() }
    @objc func fitImage(_ sender: Any? = nil) { editor.resetZoom() }

    @objc func selectTool(_ sender: NSMenuItem) {
        editor.pending = nil
        editor.tool = Tool.allCases[sender.tag]
    }

    func canPerform(_ action: Selector?) -> Bool {
        switch action {
        case #selector(copyImage(_:)), #selector(saveImage(_:)): editor.image != nil
        case #selector(clearImage(_:)): editor.image != nil || pendingImage != nil
        case #selector(undoMark(_:)): editor.canUndo
        case #selector(redoMark(_:)): editor.canRedo
        default: true
        }
    }
}
