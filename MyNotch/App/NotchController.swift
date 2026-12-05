import AppKit
import Defaults
import SwiftUI

/// The black window over the camera housing. The window keeps one size (the open notch's) and the
/// shape animates inside it; wherever the shape isn't, the window lets clicks through.
///
/// Opening: hover the notch, or a shortcut. Either way it takes the keyboard. A hover-open closes
/// when the mouse leaves, until you click or type inside; then it stays until you click elsewhere,
/// press Esc or switch apps, so drawing or typing never closes it by accident.
final class NotchController {
    var onExpand: (() -> Void)?
    var onCollapse: (() -> Void)?
    /// Esc is ignored while this returns false (a stroke in progress handles it itself).
    var canCloseWithEscape: () -> Bool = { true }

    let model: NotchModel
    private let panel = NotchPanel()
    private var screen: NSScreen?
    /// Clicked inside: hover-out no longer closes it.
    private var engaged = false
    private var pinned = false
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var leaveWork: DispatchWorkItem?
    private var enterWork: DispatchWorkItem?
    /// Drag pasteboard count at the last press, to tell a new file drag from an old one.
    private var dragChangeAtPress = NSPasteboard(name: .drag).changeCount
    private var peekWork: DispatchWorkItem?
    private var toastWork: DispatchWorkItem?

    init<Content: View>(model: NotchModel, content: Content) {
        self.model = model
        let hosting = NotchHostingView(rootView: AnyView(content))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        panel.ignoresMouseEvents = true
    }

    func start() {
        placeOnScreen()
        panel.orderFrontRegardless()
        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        add(NSEvent.addGlobalMonitorForEvents(matching: moved) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        })
        add(NSEvent.addLocalMonitorForEvents(matching: moved) { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        })
        // Clicks in other apps close an engaged notch and a peek.
        add(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            // A new drag replaces the drag pasteboard; remember where it stood before this press.
            let change = NSPasteboard(name: .drag).changeCount
            MainActor.assumeIsolated { self?.dragChangeAtPress = change }
        })
        add(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        })
        add(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.clickedInApp(event) }
            return event
        })
        add(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.window === self?.window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyCode = event.keyCode
            let digit = event.charactersIgnoringModifiers.flatMap(Int.init)
            let switched = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isExpanded else { return false }
                // Typing means you're using it: hover-out no longer closes it.
                self.engaged = true
                return self.switchTab(flags: flags, keyCode: keyCode, digit: digit)
            }
            return switched ? nil : event
        })
        add(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Esc in our own alerts and file panels belongs to them.
            guard event.keyCode == 53, event.window === self?.window else { return event }
            let closed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.model.mode != .collapsed, self.canCloseWithEscape() else { return false }
                self.collapse()
                return true
            }
            return closed ? nil : event
        })
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeOnScreen() }
        })
        // A full-screen app's Space can come up without the panel; put it back in front there.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.placeOnScreen()
                self.panel.orderFrontRegardless()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.engaged, !self.pinned, !self.model.holdOpen else { return }
                self.collapse()
            }
        })
    }

    var isExpanded: Bool { model.mode == .expanded }

    /// `focus`: take keystrokes right away (shortcut or a click on the peek).
    /// `stay`: don't close on hover-out, outside clicks or app switches, without taking focus (debug screenshots).
    func expand(tab: NotchTab? = nil, focus: Bool, stay: Bool = false) {
        pinned = stay
        if let tab { model.tab = tab }
        peekWork?.cancel()
        leaveWork?.cancel()
        let wasExpanded = isExpanded
        setMode(.expanded)
        if focus {
            engage()
        } else if stay {
            engaged = true
        } else {
            // Hover-open takes the keyboard too (search fields work right away) without bringing
            // MyNotch forward; the app you were in stays active and gets it back on close.
            panel.makeKey()
        }
        if !wasExpanded { onExpand?() }
    }

    func collapse() {
        pinned = false
        leaveWork?.cancel()
        peekWork?.cancel()
        let wasExpanded = isExpanded
        engaged = false
        setMode(.collapsed)
        panel.makeFirstResponder(nil)
        if panel.isKeyWindow { panel.resignKey() }
        if wasExpanded { onCollapse?() }
    }

    func toggle(tab: NotchTab? = nil) {
        if isExpanded, tab == nil || tab == model.tab { collapse() } else { expand(tab: tab, focus: true) }
    }

    /// Small preview under the notch; it hides itself after `seconds`.
    func peek(seconds: TimeInterval = 5) {
        guard !isExpanded else { return }
        setMode(.peek)
        peekWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.model.mode == .peek else { return }
                self.setMode(.collapsed)
            }
        }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// ⌘1–⌘9, ⌘0 or ⌃1–⌃0: that tab. ⌃Tab / ⌃⇧Tab: next / previous. False when the key isn't one of these.
    private func switchTab(flags: NSEvent.ModifierFlags, keyCode: UInt16, digit: Int?) -> Bool {
        let tabs = NotchTab.bar
        // ⌘0 is the tenth tab.
        if flags == .command || flags == .control, let index = digit.map({ $0 == 0 ? 9 : $0 - 1 }), tabs.indices.contains(index) {
            withAnimation(.easeOut(duration: 0.15)) { model.tab = tabs[index] }
            return true
        }
        guard keyCode == 48, flags == .control || flags == [.control, .shift] else { return false } // Tab
        let index = tabs.firstIndex(of: model.tab) ?? 0
        let step = flags.contains(.shift) ? -1 : 1
        withAnimation(.easeOut(duration: 0.15)) { model.tab = tabs[(index + step + tabs.count) % tabs.count] }
        return true
    }

    /// A one-line note under the closed notch for `seconds`.
    func toast(_ toast: NotchToast, seconds: TimeInterval = 1.8) {
        guard model.mode == .collapsed else { return }
        toastWork?.cancel()
        withAnimation(NotchLayout.motion) { model.toast = toast }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                withAnimation(NotchLayout.motion) { self.model.toast = nil }
            }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Alerts and file panels are raised above this window.
    var window: NSWindow { panel }

    // MARK: - Private

    private func setMode(_ mode: NotchModel.Mode) {
        guard model.mode != mode else { return }
        withAnimation(NotchLayout.motion) { model.mode = mode }
        // The new shape is laid out on the next pass; then decide again whether the pointer is over it.
        DispatchQueue.main.async { [weak self] in self?.updateMousePassThrough() }
    }

    /// Where the black shape is on screen: centred on the camera, hanging from the top.
    private var visibleRect: NSRect {
        guard let screen else { return .zero }
        let size = model.visibleSize
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Takes clicks only over the shape, so the transparent rest of the window never blocks apps below.
    private func updateMousePassThrough() {
        let over = visibleRect.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
    }

    private func engage() {
        engaged = true
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func add(_ monitor: Any?) {
        if let monitor { monitors.append(monitor) }
    }

    private func placeOnScreen() {
        guard let screen = NotchGeometry.screen() else { return }
        self.screen = screen
        model.notchSize = NotchGeometry.notchSize(of: screen)
        let size = NotchLayout.windowSize(notch: model.notchSize)
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true)
        // Moving onto another display's full-screen Space doesn't show the panel there until reordered.
        panel.orderFrontRegardless()
    }

    /// The closed notch, including its wings, with the camera housing's height.
    private var hotRect: NSRect {
        guard let screen else { return .zero }
        return NotchGeometry.hoverRect(screenFrame: screen.frame, notchSize: model.notchSize,
                                       visibleWidth: model.visibleSize.width)
    }

    private func mouseMoved() {
        let point = NSEvent.mouseLocation
        // Moves to the screen under the pointer, but never while open.
        if model.mode == .collapsed, NSScreen.screens.count > 1, Defaults[.followMouseScreen],
           let under = NotchGeometry.screenUnderMouse(), under != screen {
            placeOnScreen()
        }
        updateMousePassThrough()
        switch model.mode {
        case .collapsed where isDraggingFiles && hotRect.insetBy(dx: -20, dy: -6).contains(point):
            expand(tab: .shelf, focus: false)
        case .collapsed:
            // Open only when the pointer rests on the notch, not when it passes through on
            // its way to the menu bar (RinKeys keeps its sheet only on deliberate movement).
            if !Defaults[.hoverToOpen] || !hotRect.contains(point) {
                enterWork?.cancel()
                enterWork = nil
            } else if enterWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.enterWork = nil
                        if self.model.mode == .collapsed, self.hotRect.contains(NSEvent.mouseLocation) {
                            self.expand(focus: false)
                        }
                    }
                }
                enterWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Defaults[.hoverDelay], execute: work)
            }
        case .peek:
            break // Reaching the thumbnail from above crosses the notch; a click opens it instead.
        case .expanded:
            guard !engaged else { return }
            if visibleRect.insetBy(dx: -10, dy: -10).contains(point) {
                leaveWork?.cancel()
                leaveWork = nil
            } else if leaveWork == nil {
                // A short grace period so a quick wiggle past the edge doesn't close it.
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.engaged else { return }
                        self.collapse()
                    }
                }
                leaveWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        }
    }

    /// Files are being dragged (from Finder, a browser…) since the last mouse press.
    private var isDraggingFiles: Bool {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return false }
        let pasteboard = NSPasteboard(name: .drag)
        return pasteboard.changeCount != dragChangeAtPress && pasteboard.types?.contains(.fileURL) == true
    }

    private func clickedOutside() {
        if pinned || model.holdOpen { return }
        if engaged || model.mode == .peek { collapse() }
    }

    private func clickedInApp(_ event: NSEvent) {
        guard event.window === panel else { return }
        if isExpanded, !engaged { engage() }
    }
}

private final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar, so it covers the area beside the camera housing when open.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
}

/// Not generic on purpose: Swift 6.3's optimizer crashes on a generic NSHostingView subclass's deinit.
private final class NotchHostingView: NSHostingView<AnyView> {
    // The first click in a not-yet-key panel should still hit buttons and the canvas.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
