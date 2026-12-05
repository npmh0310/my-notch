import AppKit

/// One notched display silhouette for the app icon and the menu bar.
enum BrandMark {
    static func paths(in rect: CGRect) -> (frame: CGPath, notch: CGPath) {
        func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> CGPath {
            let box = CGRect(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height,
                             width: width * rect.width, height: height * rect.height)
            let corner = radius * min(rect.width, rect.height)
            return CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        // Even-odd fill leaves the display open, with a sturdy edge at menu-bar sizes.
        let frame = CGMutablePath()
        frame.addPath(rounded(0.06, 0.22, 0.88, 0.58, radius: 0.09))
        frame.addPath(rounded(0.13, 0.29, 0.74, 0.44, radius: 0.035))
        let notch = rounded(0.34, 0.63, 0.32, 0.17, radius: 0.035)
        return (frame, notch)
    }

    /// macOS supplies the tint for either appearance of the menu bar.
    static func templateImage(pointSize: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let mark = paths(in: rect.insetBy(dx: 1, dy: 1))
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(mark.frame)
            context.fillPath(using: .evenOdd)
            context.addPath(mark.notch)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MyNotch"
        return image
    }

    /// macOS icon grid: 824pt artwork inside a 1024pt transparent canvas.
    static func drawAppIcon(in context: CGContext, size: CGFloat) {
        let body = CGRect(x: size * 100 / 1024, y: size * 100 / 1024,
                          width: size * 824 / 1024, height: size * 824 / 1024)
        let corner = size * 185 / 1024
        let tile = CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner, transform: nil)
        context.setFillColor(CGColor(red: 0.94, green: 0.24, blue: 0.22, alpha: 1))
        context.addPath(tile)
        context.fillPath()

        let markSize = size * 0.64
        let mark = paths(in: CGRect(x: (size - markSize) / 2, y: (size - markSize) / 2,
                                   width: markSize, height: markSize))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(mark.frame)
        context.fillPath(using: .evenOdd)
        context.addPath(mark.notch)
        context.fillPath()
    }
}
