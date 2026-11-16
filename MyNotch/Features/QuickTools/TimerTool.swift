import AppKit
import Observation

/// One timer: a stopwatch counting up, or a countdown that rings when it ends.
@Observable
final class TimerTool {
    enum Mode { case stopwatch, countdown }

    private(set) var mode: Mode = .countdown
    /// Counting since this moment; nil while paused or idle.
    private(set) var startedAt: Date?
    /// Time counted before the last pause.
    private(set) var accumulated: TimeInterval = 0
    /// A countdown's full length.
    private(set) var duration: TimeInterval = 0
    private(set) var label = ""
    @ObservationIgnored var onFinish: ((String) -> Void)?
    @ObservationIgnored private var ring: Timer?

    static let presets: [(title: String, minutes: Double)] = [("1 phút", 1), ("5 phút", 5), ("10 phút", 10),
                                                               ("Pomodoro 25", 25), ("50 phút", 50)]

    var isRunning: Bool { startedAt != nil }
    /// Running or paused part-way.
    var isActive: Bool { isRunning || accumulated > 0 }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { now.timeIntervalSince($0) } ?? 0)
    }

    func remaining(at now: Date) -> TimeInterval { max(0, duration - elapsed(at: now)) }

    /// What the clock shows: time left for a countdown, time gone for a stopwatch.
    func shown(at now: Date) -> TimeInterval { mode == .countdown ? remaining(at: now) : elapsed(at: now) }

    func startCountdown(minutes: Double, label: String) {
        reset()
        mode = .countdown
        duration = minutes * 60
        self.label = label
        resume()
    }

    func startStopwatch() {
        reset()
        mode = .stopwatch
        label = "Bấm giờ"
        resume()
    }

    func resume() {
        guard startedAt == nil else { return }
        startedAt = Date()
        scheduleRing()
    }

    func pause() {
        guard let startedAt else { return }
        accumulated += Date().timeIntervalSince(startedAt)
        self.startedAt = nil
        ring?.invalidate()
    }

    func reset() {
        ring?.invalidate()
        startedAt = nil
        accumulated = 0
    }

    private func scheduleRing() {
        ring?.invalidate()
        guard mode == .countdown else { return }
        ring = Timer.scheduledTimer(withTimeInterval: remaining(at: Date()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private func finish() {
        let label = label
        reset()
        NSSound(named: "Glass")?.play()
        onFinish?(label)
    }

    /// "4:05", "1:02:03"; with `hundredths`, "4:05.37".
    nonisolated static func format(_ seconds: TimeInterval, hundredths: Bool = false) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        var text = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        if hundredths { text += String(format: ".%02d", Int(seconds * 100) % 100) }
        return text
    }
}

/// Ignores the keyboard for a while so it can be wiped. The mouse still works, to unlock early.
@Observable
final class KeyboardLock {
    private(set) var until: Date?
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var end: Timer?

    var isOn: Bool { until != nil }

    /// False without the Accessibility permission.
    @discardableResult
    func lock(seconds: TimeInterval = 120) -> Bool {
        guard AXIsProcessTrusted() else {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary)
            return false
        }
        unlock()
        // keyDown, keyUp, flagsChanged and NX_SYSDEFINED (14: volume, brightness, media keys).
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
                               | (1 << CGEventType.flagsChanged.rawValue) | (1 << 14))
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: keyboardLockCallback, userInfo: refcon) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        until = Date().addingTimeInterval(seconds)
        end = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlock() }
        }
        return true
    }

    func unlock() {
        end?.invalidate()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        until = nil
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }
}

/// Swallows every key event while the lock is on.
nonisolated private func keyboardLockCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        let lock = Unmanaged<KeyboardLock>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated { lock.reenable() }
        return Unmanaged.passUnretained(event)
    }
    return nil
}
