import AppKit
import Testing
@testable import MyNotch

struct BrandMarkTests {
    @Test func displayKeepsAnOpenCenterAndAnAttachedNotch() {
        let mark = BrandMark.paths(in: CGRect(x: 10, y: 20, width: 100, height: 100))
        #expect(mark.frame.contains(CGPoint(x: 20, y: 70), using: .evenOdd))
        #expect(!mark.frame.contains(CGPoint(x: 60, y: 70), using: .evenOdd))
        #expect(mark.notch.contains(CGPoint(x: 60, y: 90)))
        #expect(mark.notch.contains(CGPoint(x: 60, y: 85)))
        #expect(mark.frame.boundingBoxOfPath.contains(mark.notch.boundingBoxOfPath))
    }

    @Test func menuMarkUsesSystemTintAtNativeSizes() {
        for size: CGFloat in [16, 18, 22] {
            let image = BrandMark.templateImage(pointSize: size)
            #expect(image.isTemplate)
            #expect(image.size == CGSize(width: size, height: size))
            #expect(image.tiffRepresentation != nil)
        }
    }
}
