import AppKit
import Defaults
import SwiftUI
import XCTest
@testable import MyNotch

nonisolated final class ClipboardInteractionTests: XCTestCase {
    @MainActor func testEverySelectedImageStaysInsideTheVisibleList() async throws {
        let savedPins = Defaults[.clipboardPins]
        Defaults[.clipboardPins] = []
        let store = ClipboardStore()
        Defaults[.clipboardPins] = savedPins
        for index in 0..<10 {
            let image = NSImage(size: CGSize(width: index.isMultiple(of: 2) ? 300 : 120, height: 200), flipped: false) { rect in
                NSColor.systemBlue.setFill()
                rect.fill()
                return true
            }
            store.record(.init(date: .now, appName: "Test", text: nil, image: image,
                               imageData: try XCTUnwrap(image.tiffRepresentation), imageType: .tiff,
                               pixelSize: image.size))
        }
        let host = NSHostingView(rootView: ClipboardView(store: store, pasteStack: PasteStack(), onPaste: { _ in })
            .frame(width: NotchLayout.bodyWidth, height: NotchLayout.bodyHeight).clipped())
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: NotchLayout.bodyWidth, height: NotchLayout.bodyHeight),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
        let rows = try XCTUnwrap(window.firstResponder as? NSView)
        let stride = (rows.bounds.height + DS.Space.xxs) / CGFloat(store.history.count)
        for index in 1..<store.history.count {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{F701}",
                    charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125)))
            }
            try await Task.sleep(for: .milliseconds(100))
            let selected = rows.convert(NSRect(x: 0, y: CGFloat(index) * stride, width: rows.bounds.width,
                                               height: stride - DS.Space.xxs), to: host)
            let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: host).intersection(host.bounds)
            XCTAssertGreaterThanOrEqual(selected.minY, viewport.minY - 1, "Image \(index) is clipped at the top")
            XCTAssertLessThanOrEqual(selected.maxY, viewport.maxY + 1, "Image \(index) is clipped at the bottom")
        }
        // A fresh copy changes the selected clip even when its row index stays the same.
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        store.record(.init(date: .now, appName: "Test", text: "New copy", image: nil))
        try await Task.sleep(for: .milliseconds(200))
        let selected = rows.convert(NSRect(x: 0, y: 9 * stride, width: rows.bounds.width,
                                           height: stride - DS.Space.xxs), to: host)
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: host).intersection(host.bounds)
        XCTAssertLessThanOrEqual(selected.maxY, viewport.maxY + 1, "A new copy must keep the selection visible")
    }

    @MainActor func testArrowsScrollAndReturnPastesSelectedClip() async throws {
        let savedPins = Defaults[.clipboardPins]
        Defaults[.clipboardPins] = (0..<30).map { "Clipboard test \($0)" }
        let store = ClipboardStore()
        Defaults[.clipboardPins] = savedPins
        var pasted: [ClipboardStore.Clip] = []
        let host = NSHostingView(rootView: ClipboardView(store: store, pasteStack: PasteStack()) { pasted = $0 }
            .frame(width: NotchLayout.bodyWidth, height: NotchLayout.bodyHeight))
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: NotchLayout.bodyWidth, height: NotchLayout.bodyHeight),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
        let listView = try XCTUnwrap(window.firstResponder as? NSView)
        let listTop = listView.convert(.zero, to: scroll.documentView).y
        let start = scroll.contentView.bounds.origin
        func press(_ key: UInt16, _ characters: String) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key)))
            }
        }
        for _ in 0..<29 {
            try press(125, "\u{F701}")
            try await Task.sleep(for: .milliseconds(15))
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNotEqual(scroll.contentView.bounds.origin, start, "The selected row must scroll into view")
        XCTAssertEqual(scroll.documentVisibleRect.maxY, try XCTUnwrap(scroll.documentView).bounds.maxY, accuracy: 1,
                       "The last selected row must be fully visible")
        try press(36, "\r")
        XCTAssertEqual(pasted.first?.text, "Clipboard test 29")
        for _ in 0..<29 {
            try press(126, "\u{F700}")
            try await Task.sleep(for: .milliseconds(15))
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertLessThanOrEqual(scroll.documentVisibleRect.minY, listTop + 1, "The first selected row must be visible again")
        try press(36, "\r")
        XCTAssertEqual(pasted.first?.text, "Clipboard test 0")

        // Preview text can take focus away from the list; Return must still paste.
        let preview = try XCTUnwrap(descendants(host).compactMap { $0 as? NSTextField }
            .first { $0.isSelectable && !$0.isEditable })
        XCTAssertTrue(window.makeFirstResponder(preview))
        pasted = []
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: enter), "Return must work outside the list's keyboard focus")
        XCTAssertEqual(pasted.first?.text, "Clipboard test 0")
    }
}
