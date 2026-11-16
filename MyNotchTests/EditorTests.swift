import XCTest
import AppKit
@testable import MyNotch

nonisolated final class EditorTests: XCTestCase {
    @MainActor func testHiddenImageCleanupReleasesDocumentAndUndoState() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(editor.makeMark(at: CGPoint(x: 10, y: 10)))
        editor.add(editor.makeMark(at: CGPoint(x: 20, y: 20)))
        editor.undo()
        editor.pending = editor.makeMark(at: .zero)
        editor.text = "Ghi chú cũ"
        editor.scheduleCleanup()
        let timer = try XCTUnwrap(editor.cleanupTimer)
        XCTAssertEqual(timer.fireDate.timeIntervalSinceNow, 180, accuracy: 1)
        timer.fire()
        XCTAssertNil(editor.image)
        XCTAssertNil(editor.pending)
        XCTAssertNil(editor.cleanupTimer)
        XCTAssertTrue(editor.marks.isEmpty)
        XCTAssertTrue(editor.text.isEmpty)
        XCTAssertFalse(editor.canUndo)
        XCTAssertFalse(editor.canRedo)
        XCTAssertFalse(editor.isDirty)
        XCTAssertFalse(timer.isValid)
        editor.undo()
        editor.redo()
        XCTAssertTrue(editor.marks.isEmpty)
    }

    @MainActor func testReopeningOrReplacingImageCancelsCleanup() throws {
        let editor = Editor()
        editor.scheduleCleanup()
        XCTAssertNil(editor.cleanupTimer)
        try editor.load(fixture())
        editor.scheduleCleanup()
        let first = try XCTUnwrap(editor.cleanupTimer)
        editor.cancelCleanup()
        XCTAssertFalse(first.isValid)
        XCTAssertNil(editor.cleanupTimer)
        XCTAssertNotNil(editor.image)
        editor.scheduleCleanup()
        let second = try XCTUnwrap(editor.cleanupTimer)
        XCTAssertThrowsError(try editor.load(NSImage(size: .zero)))
        XCTAssertTrue(second.isValid, "An invalid replacement must leave the cleanup scheduled")
        try editor.load(fixture(width: 100, height: 100))
        XCTAssertFalse(second.isValid)
        XCTAssertNil(editor.cleanupTimer)
        XCTAssertEqual(editor.pixelSize.width, 100)
    }

    @MainActor func testPenSmoothsCornersAndKeepsEndpointsAndDots() throws {
        let editor = Editor()
        try editor.load(fixture(transparent: true))
        editor.add(Mark(tool: .pen, points: [CGPoint(x: 20, y: 80), CGPoint(x: 80, y: 20),
                                           CGPoint(x: 140, y: 80)], color: .red, width: 6))
        editor.add(Mark(tool: .pen, points: [CGPoint(x: 200, y: 40)], color: .red, width: 6))
        let output = try XCTUnwrap(NSBitmapImageRep(data: editor.png()))
        for point in [CGPoint(x: 20, y: 80), CGPoint(x: 80, y: 35), CGPoint(x: 140, y: 80),
                      CGPoint(x: 200, y: 40)] {
            XCTAssertGreaterThan(try XCTUnwrap(output.colorAt(x: Int(point.x), y: Int(point.y))).alphaComponent, 0.9)
        }
        XCTAssertEqual(try XCTUnwrap(output.colorAt(x: 80, y: 20)).alphaComponent, 0,
                       "The sharp polyline corner should be rounded off")
        XCTAssertEqual(output.pixelsWide, 320)
        XCTAssertEqual(output.pixelsHigh, 180)
    }

    @MainActor func testPenCaptureSkipsDuplicatesAndIncludesReleasePoint() throws {
        let editor = Editor()
        editor.tool = .pen
        try editor.load(fixture())
        let view = DrawingView(editor: editor)
        view.setFrameSize(CGSize(width: 800, height: 600))
        let start = CGPoint(x: view.imageFrame.midX, y: view.imageFrame.midY)
        let end = CGPoint(x: start.x + 30, y: start.y + 20)
        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                                            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, at: start))
        view.mouseDragged(with: try event(.leftMouseDragged, at: start))
        XCTAssertEqual(editor.pending?.points.count, 1)
        view.mouseUp(with: try event(.leftMouseUp, at: end))
        let mark = try XCTUnwrap(editor.marks.first)
        XCTAssertEqual(mark.points.count, 2)
        XCTAssertEqual(mark.points.last, view.imagePoint(at: end))
        XCTAssertNil(editor.pending)
    }

    @MainActor func testClearImageDropsImageHistoryAndViewport() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(editor.makeMark(at: CGPoint(x: 10, y: 10)))
        editor.add(editor.makeMark(at: CGPoint(x: 20, y: 20)))
        editor.undo()
        editor.pending = editor.makeMark(at: .zero)
        editor.zoom = 4
        editor.pan = CGPoint(x: 100, y: 100)
        editor.text = "Old note"
        editor.clearImage()
        XCTAssertNil(editor.image)
        XCTAssertNil(editor.pending)
        XCTAssertEqual(editor.pixelSize, .zero)
        XCTAssertTrue(editor.marks.isEmpty)
        XCTAssertFalse(editor.canUndo)
        XCTAssertFalse(editor.canRedo)
        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(editor.zoom, 1)
        XCTAssertEqual(editor.pan, .zero)
        XCTAssertTrue(editor.text.isEmpty)
        XCTAssertThrowsError(try editor.png())
        try editor.load(fixture())
        XCTAssertNotNil(editor.image)
        XCTAssertFalse(editor.canUndo)
    }

    @MainActor private func fixture(width: Int = 320, height: Int = 180, transparent: Bool = false) -> NSImage {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        let bytes = bitmap.bitmapData!
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bitmap.bytesPerRow + x * 4
                bytes[offset] = y < height / 2 ? 255 : 0
                bytes[offset + 1] = y < height / 2 ? 255 : 0
                bytes[offset + 2] = 255
                bytes[offset + 3] = transparent ? 0 : 255
            }
        }
        // A Retina image's point size can differ from the real pixel count.
        return NSImage(cgImage: bitmap.cgImage!, size: NSSize(width: width / 2, height: height / 2))
    }

    @MainActor func testRetinaExportPreservesPixelsAndOrientation() throws {
        let editor = Editor()
        try editor.load(fixture())
        let output = NSBitmapImageRep(data: try editor.png())!
        XCTAssertEqual(output.pixelsWide, 320)
        XCTAssertEqual(output.pixelsHigh, 180)
        XCTAssertGreaterThan(output.colorAt(x: 10, y: 10)!.redComponent, 0.95)
        XCTAssertLessThan(output.colorAt(x: 10, y: 170)!.redComponent, 0.05)
        XCTAssertGreaterThan(output.colorAt(x: 10, y: 170)!.blueComponent, 0.95)
    }

    @MainActor func testAllDrawingToolsExportInTopLeftCoordinates() throws {
        for tool in [Tool.pen, .ellipse, .rectangle, .arrow, .line] {
            let editor = Editor()
            try editor.load(fixture())
            editor.add(Mark(tool: tool, points: [CGPoint(x: 20, y: 20), CGPoint(x: 70, y: 50)],
                            color: .red, width: 4))
            let output = NSBitmapImageRep(data: try editor.png())!
            var redPixels = 0
            for y in 15..<56 {
                for x in 15..<76 {
                    let pixel = output.colorAt(x: x, y: y)!
                    if pixel.redComponent > 0.8 && pixel.greenComponent < 0.2 { redPixels += 1 }
                }
            }
            XCTAssertGreaterThan(redPixels, 20, "Missing or misplaced \(tool)")
            XCTAssertGreaterThan(output.colorAt(x: 100, y: 20)!.greenComponent, 0.95)
        }
    }

    @MainActor func testVietnameseTextExportsUprightNearAnchor() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(Mark(tool: .text, points: [CGPoint(x: 10, y: 10)], color: .red,
                        width: 3, text: "Ghi chú", fontSize: 24))
        let output = NSBitmapImageRep(data: try editor.png())!
        var redPixels = 0
        for y in 10..<55 {
            for x in 10..<130 {
                let pixel = output.colorAt(x: x, y: y)!
                if pixel.redComponent > 0.8 && pixel.greenComponent < 0.2 { redPixels += 1 }
            }
        }
        XCTAssertGreaterThan(redPixels, 70)
    }

    @MainActor func testTransparentSourceStaysTransparentOnExport() throws {
        let editor = Editor()
        try editor.load(fixture(transparent: true))
        let output = NSBitmapImageRep(data: try editor.png())!
        XCTAssertEqual(output.colorAt(x: 100, y: 100)!.alphaComponent, 0, accuracy: 0.01)
    }

    @MainActor func testHistoryDirtyStateAndNewImageReset() throws {
        let editor = Editor()
        try editor.load(fixture())
        XCTAssertFalse(editor.isDirty)
        editor.add(editor.makeMark(at: CGPoint(x: 20, y: 20)))
        XCTAssertTrue(editor.canUndo)
        XCTAssertTrue(editor.isDirty)
        editor.didSave()
        XCTAssertFalse(editor.isDirty)
        editor.undo()
        XCTAssertTrue(editor.isDirty)
        XCTAssertTrue(editor.canRedo)
        editor.redo()
        XCTAssertFalse(editor.isDirty)
        editor.undo()
        editor.add(editor.makeMark(at: .zero))
        XCTAssertFalse(editor.canRedo)
        try editor.load(fixture())
        XCTAssertTrue(editor.marks.isEmpty)
        XCTAssertFalse(editor.canUndo)
        XCTAssertFalse(editor.canRedo)
        XCTAssertFalse(editor.isDirty)
    }

    @MainActor func testInvalidImageDoesNotReplaceExistingWork() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(editor.makeMark(at: .zero))
        XCTAssertThrowsError(try editor.load(NSImage(size: .zero)))
        XCTAssertEqual(editor.marks.count, 1)
        XCTAssertEqual(editor.pixelSize, CGSize(width: 320, height: 180))
    }

    @MainActor func testCopyAcknowledgesOnlyCopiedEditsAndPreservesExportAndHistory() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(editor.makeMark(at: CGPoint(x: 20, y: 20)))
        let expected = try editor.png()
        editor.didCopy()
        XCTAssertEqual(try editor.png(), expected)
        XCTAssertFalse(editor.isDirty)
        XCTAssertTrue(editor.canUndo)
        XCTAssertTrue(editor.status.contains("Đã copy"))
        editor.undo()
        XCTAssertTrue(editor.isDirty)
        editor.redo()
        XCTAssertFalse(editor.isDirty)
        editor.add(editor.makeMark(at: CGPoint(x: 40, y: 40)))
        XCTAssertTrue(editor.isDirty)
    }

    @MainActor func testFitCentersImageAndHandlesEmptyAreas() {
        let fit = DrawingView.fit(image: CGSize(width: 2000, height: 1000),
                                  inside: CGRect(x: 32, y: 32, width: 800, height: 600))
        XCTAssertEqual(fit, CGRect(x: 32, y: 132, width: 800, height: 400))
        XCTAssertEqual(DrawingView.fit(image: .zero, inside: .zero), .zero)
    }

    @MainActor func testExportWithoutImageFails() {
        XCTAssertThrowsError(try Editor().png())
    }

    @MainActor func testZoomKeepsImagePixelUnderPointer() throws {
        let editor = Editor()
        try editor.load(fixture())
        let view = DrawingView(editor: editor)
        view.setFrameSize(CGSize(width: 800, height: 600))
        let anchor = CGPoint(x: 450, y: 330)
        let before = try XCTUnwrap(view.imagePoint(at: anchor))
        view.zoom(by: 3, at: anchor)
        let after = try XCTUnwrap(view.imagePoint(at: anchor))
        XCTAssertEqual(editor.zoom, 3)
        XCTAssertEqual(before.x, after.x, accuracy: 0.001)
        XCTAssertEqual(before.y, after.y, accuracy: 0.001)
    }

    @MainActor func testZoomLimitsPanBoundsAndNewImageReset() throws {
        let editor = Editor()
        try editor.load(fixture())
        let view = DrawingView(editor: editor)
        view.setFrameSize(CGSize(width: 800, height: 600))
        let original = view.imageFrame
        view.zoom(by: 100, at: CGPoint(x: 400, y: 300))
        XCTAssertEqual(editor.zoom, 16)
        view.pan(by: CGPoint(x: 1_000_000, y: -1_000_000))
        XCTAssertEqual(view.imageFrame.minX, 32, accuracy: 0.001)
        XCTAssertEqual(view.imageFrame.maxY, 568, accuracy: 0.001)
        view.setFrameSize(CGSize(width: 500, height: 400))
        XCTAssertLessThanOrEqual(view.imageFrame.minX, 32)
        XCTAssertGreaterThanOrEqual(view.imageFrame.maxY, 368)
        view.zoom(by: .nan, at: .zero)
        view.zoom(by: -1, at: .zero)
        XCTAssertEqual(editor.zoom, 16)
        view.setFrameSize(CGSize(width: 800, height: 600))
        view.zoom(by: 0.0001, at: .zero)
        XCTAssertEqual(editor.zoom, 1)
        XCTAssertEqual(editor.pan, .zero)
        XCTAssertEqual(view.imageFrame, original)
        view.zoom(by: 2, at: CGPoint(x: 400, y: 300))
        try editor.load(fixture())
        XCTAssertEqual(editor.zoom, 1)
        XCTAssertEqual(editor.pan, .zero)
    }

    @MainActor func testNativeScrollZoomAndExportIgnoreViewport() throws {
        let editor = Editor()
        try editor.load(fixture())
        editor.add(editor.makeMark(at: CGPoint(x: 20, y: 20)))
        let png = try editor.png()
        let view = DrawingView(editor: editor)
        view.setFrameSize(CGSize(width: 800, height: 600))
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line,
                                           wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        view.scrollWheel(with: event)
        XCTAssertGreaterThan(editor.zoom, 1)
        view.pan(by: CGPoint(x: 20, y: 10))
        XCTAssertEqual(try editor.png(), png)
        XCTAssertEqual(editor.marks.count, 1)
        editor.pending = editor.makeMark(at: .zero)
        let zoom = editor.zoom
        let pan = editor.pan
        view.scrollWheel(with: event)
        view.pan(by: CGPoint(x: 100, y: 100))
        XCTAssertEqual(editor.zoom, zoom)
        XCTAssertEqual(editor.pan, pan)
    }
}
