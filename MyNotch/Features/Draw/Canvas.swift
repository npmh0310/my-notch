import AppKit
import SwiftUI

struct Canvas: NSViewRepresentable {
    @ObservedObject var editor: Editor

    func makeNSView(context: Context) -> DrawingView { DrawingView(editor: editor) }
    func updateNSView(_ view: DrawingView, context: Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

final class DrawingView: NSView {
    let editor: Editor
    private var spaceHeld = false
    private var panStart: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Ảnh đang chỉnh sửa")
        setAccessibilityHelp("Cuộn hoặc chụm hai ngón để zoom. Giữ Space và kéo để di chuyển ảnh. Command 0 vừa khung; Command Z hoàn tác, Command Y làm lại.")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Hosting controllers intercept undo; canvas commands must use the annotation history.
    @objc func undo(_ sender: Any?) { editor.undo() }
    @objc func redo(_ sender: Any?) { editor.redo() }
    @objc func copy(_ sender: Any?) {
        NSApplication.shared.sendAction(#selector(AppDelegate.copyImage(_:)), to: nil, from: sender)
    }

    private var fittedFrame: CGRect {
        Self.fit(image: editor.pixelSize, inside: bounds.insetBy(dx: 32, dy: 32))
    }

    var imageFrame: CGRect {
        let fit = fittedFrame
        let size = CGSize(width: fit.width * editor.zoom, height: fit.height * editor.zoom)
        let pan = boundedPan(editor.pan, size: size)
        return CGRect(x: fit.midX - size.width / 2 + pan.x,
                      y: fit.midY - size.height / 2 + pan.y, width: size.width, height: size.height)
    }

    private func boundedPan(_ offset: CGPoint, size: CGSize) -> CGPoint {
        let area = bounds.insetBy(dx: 32, dy: 32)
        let limitX = max(0, (size.width - area.width) / 2)
        let limitY = max(0, (size.height - area.height) / 2)
        return CGPoint(x: min(max(offset.x, -limitX), limitX), y: min(max(offset.y, -limitY), limitY))
    }

    func zoom(by factor: CGFloat, at anchor: CGPoint) {
        guard editor.image != nil, editor.pending == nil, factor.isFinite, factor > 0 else { return }
        let oldFrame = imageFrame
        guard oldFrame.width > 0 else { return }
        let next = min(max(editor.zoom * factor, 1), 16)
        let ratio = next / editor.zoom
        let size = CGSize(width: oldFrame.width * ratio, height: oldFrame.height * ratio)
        let offset = CGPoint(x: anchor.x - (anchor.x - oldFrame.minX) * ratio - (bounds.midX - size.width / 2),
                             y: anchor.y - (anchor.y - oldFrame.minY) * ratio - (bounds.midY - size.height / 2))
        editor.zoom = next
        editor.pan = boundedPan(offset, size: size)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func pan(by delta: CGPoint) {
        guard editor.image != nil, editor.pending == nil else { return }
        let frame = imageFrame
        let offset = CGPoint(x: frame.midX - bounds.midX + delta.x,
                             y: frame.midY - bounds.midY + delta.y)
        editor.pan = boundedPan(offset, size: frame.size)
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) {
            let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 18
            pan(by: CGPoint(x: event.scrollingDeltaX * unit, y: event.scrollingDeltaY * unit))
        } else {
            let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            zoom(by: exp(delta * (event.hasPreciseScrollingDeltas ? 0.008 : 0.10)),
                 at: convert(event.locationInWindow, from: nil))
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        }
        cancelPan()
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(cancelPan),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func cancelPan() {
        spaceHeld = false
        panStart = nil
        window?.invalidateCursorRects(for: self)
    }

    override func resignFirstResponder() -> Bool {
        cancelPan()
        return super.resignFirstResponder()
    }

    static func fit(image: CGSize, inside area: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0, area.width > 0, area.height > 0 else { return .zero }
        let scale = min(area.width / image.width, area.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        bounds.clip()
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard let image = editor.image, imageFrame.width > 0 else { return }
        let frame = imageFrame
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.14)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        NSColor.white.setFill()
        frame.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        frame.clip()
        let transform = AffineTransform(translationByX: frame.minX, byY: frame.minY)
        (transform as NSAffineTransform).concat()
        let scale = frame.width / editor.pixelSize.width
        let scaling = NSAffineTransform()
        scaling.scale(by: scale)
        scaling.concat()
        NSColor.white.setFill()
        CGRect(origin: .zero, size: editor.pixelSize).fill()
        ImageRenderer.draw(image: image, size: editor.pixelSize,
                           marks: editor.marks + (editor.pending.map { [$0] } ?? []))
        NSGraphicsContext.restoreGraphicsState()
    }

    func imagePoint(at location: CGPoint, clamp: Bool = false) -> CGPoint? {
        let frame = imageFrame
        guard frame.width > 0, clamp || frame.contains(location) else { return nil }
        let scale = editor.pixelSize.width / frame.width
        return CGPoint(x: min(max((location.x - frame.minX) * scale, 0), editor.pixelSize.width),
                       y: min(max((location.y - frame.minY) * scale, 0), editor.pixelSize.height))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if spaceHeld {
            panStart = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
            return
        }
        guard editor.image != nil,
              let point = imagePoint(at: convert(event.locationInWindow, from: nil)) else { return }
        if editor.tool == .text {
            guard !editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                editor.status = "Nhập nội dung ở hàng chữ, sau đó bấm lên ảnh"
                return
            }
            editor.add(editor.makeMark(at: point))
        } else {
            editor.pending = editor.makeMark(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if let start = panStart {
            pan(by: CGPoint(x: location.x - start.x, y: location.y - start.y))
            panStart = location
            return
        }
        guard var mark = editor.pending, let point = imagePoint(at: location, clamp: true) else { return }
        if mark.tool == .pen {
            if mark.points.last != point { mark.points.append(point) }
        } else { mark.points = [mark.points[0], point] }
        editor.pending = mark
    }

    override func mouseUp(with event: NSEvent) {
        if panStart != nil {
            panStart = nil
            window?.invalidateCursorRects(for: self)
            return
        }
        mouseDragged(with: event)
        guard let mark = editor.pending else { return }
        editor.pending = nil
        if mark.tool == .pen || mark.rect.width > 1 || mark.rect.height > 1 { editor.add(mark) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, !event.modifierFlags.contains(.command) {
            spaceHeld = true
            window?.invalidateCursorRects(for: self)
        } else if event.keyCode == 53 { editor.pending = nil; cancelPan() }
        else { super.keyDown(with: event) }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceHeld = false; window?.invalidateCursorRects(for: self) }
        else { super.keyUp(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseDown(with: event); return }
        window?.makeFirstResponder(self)
        panStart = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        if event.buttonNumber == 2 { mouseDragged(with: event) }
        else { super.otherMouseDragged(with: event) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { mouseUp(with: event) }
        else { super.otherMouseUp(with: event) }
    }

    override func resetCursorRects() {
        let cursor: NSCursor = panStart != nil ? .closedHand : (spaceHeld ? .openHand : .crosshair)
        addCursorRect(imageFrame.intersection(bounds), cursor: cursor)
    }
}
