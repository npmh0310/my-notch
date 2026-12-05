import AppKit
import Testing
@testable import MyNotch

struct TextGrabberTests {
    @Test func readsVietnameseAndEnglishFromAnImage() async throws {
        let text = "Hello world, xin chào thế giới" as NSString
        let image = NSImage(size: NSSize(width: 1100, height: 200), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            text.draw(at: NSPoint(x: 20, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
            return true
        }
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let read = try await TextGrabber.recognize(cg)
        #expect(read.contains("xin chào thế giới"))
        #expect(read.contains("Hello world"))
    }
}
