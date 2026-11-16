import AppKit
import ApplicationServices
import Observation

/// "Copy liên tục": while on, every copy joins one batch; the next ⌘V (or ↩ in the Clipboard tab)
/// pastes the whole batch at once, in the order copied, then switches off. Press ⌃ twice to toggle.
///
/// ⌘V is caught with an event tap so the batch is on the clipboard before the app reads it;
/// that, and seeing ⌃ in other apps, needs the Accessibility permission.
@Observable
final class PasteStack {
    private(set) var isOn = false
    /// Everything copied since it was turned on, oldest first.
    private(set) var clips: [ClipboardStore.Clip] = []

    /// Puts the batch on the clipboard as one paste (ClipboardStore.copy(_:)), without recording it.
    @ObservationIgnored var onPasteAll: (([ClipboardStore.Clip]) -> Void)?
    /// For the pill under the notch: the text, and the word on its right ("Thêm #3", "Tắt").
    @ObservationIgnored var onStatus: ((String, String?) -> Void)?
    /// Right before a paste: read a copy made a moment ago that the clipboard poll hasn't seen yet.
    @ObservationIgnored var beforePaste: (() -> Void)?

    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var controlDownAt: Date?
    @ObservationIgnored private var lastControlTap = Date.distantPast

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// Watches for the double ⌃. Without the permission this sees nothing outside MyNotch, so the
    /// Clipboard tab's button is the other way in.
    func start() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            MainActor.assumeIsolated { self?.modifiersChanged(flags) }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handler($0); return $0 }) {
            monitors.append(monitor)
        }
    }

    func toggle() { isOn ? stop(reason: "Tắt") : begin() }

    /// "#2" for a clip in this batch; nil otherwise.
    func mark(for id: UUID) -> String? {
        guard isOn, let index = clips.firstIndex(where: { $0.id == id }) else { return nil }
        return "#\(index + 1)"
    }

    /// Called for every new copy while running.
    func capture(_ clip: ClipboardStore.Clip) {
        guard isOn else { return }
        clips.append(clip)
        let text = clip.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        onStatus?(text.map { String($0.prefix(60)) } ?? "Ảnh", "Thêm #\(clips.count)")
    }

    /// The batch was pasted some other way (↩ in the Clipboard tab): done.
    func didPaste() { stop(reason: "Đã dán \(clips.count) mục") }

    // MARK: - On / off

    private func begin() {
        guard isTrusted else {
            // Shows the system prompt that leads to Privacy & Security → Accessibility.
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            onStatus?("Cho phép MyNotch trong Trợ năng rồi bật lại", nil)
            return
        }
        guard installTap() else { onStatus?("Không bật được Copy liên tục", nil); return }
        clips = []
        isOn = true
        onStatus?("Copy liên tục · copy nhiều thứ rồi ⌘V dán tất cả", "Bật")
    }

    private func stop(reason: String) {
        isOn = false
        clips = []
        removeTap()
        onStatus?("Copy liên tục", reason)
    }

    // MARK: - Double ⌃

    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let now = Date()
        if flags == .control {
            controlDownAt = now
        } else if flags.isEmpty, let down = controlDownAt {
            controlDownAt = nil
            // A tap is a short press of ⌃ alone; two within 0.4 s toggle.
            guard now.timeIntervalSince(down) < 0.3 else { return }
            if now.timeIntervalSince(lastControlTap) < 0.4 {
                lastControlTap = .distantPast
                toggle()
            } else {
                lastControlTap = now
            }
        } else {
            controlDownAt = nil
        }
    }

    // MARK: - ⌘V

    /// Before the paste reaches the app: put the whole batch on the clipboard, then switch off.
    fileprivate func willPaste() {
        guard isOn else { return }
        beforePaste?()
        guard !clips.isEmpty else { return }
        onPasteAll?(clips)
        // Let this paste go through, then switch off.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.didPaste() }
        }
    }

    private func installTap() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: pasteTapCallback, userInfo: refcon) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func reenableTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }
}

/// Runs on the main run loop (the tap's source is added there). Lets every event through.
nonisolated private func pasteTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let stack = Unmanaged<PasteStack>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { stack.reenableTap() }
        return Unmanaged.passUnretained(event)
    }
    let flags = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
    // kVK_ANSI_V = 9: plain ⌘V only, so ⌘⇧V and friends behave as usual.
    if type == .keyDown, flags == .maskCommand, event.getIntegerValueField(.keyboardEventKeycode) == 9 {
        MainActor.assumeIsolated { stack.willPaste() }
    }
    return Unmanaged.passUnretained(event)
}
