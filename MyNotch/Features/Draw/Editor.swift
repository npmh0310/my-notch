import AppKit
import Combine

enum Tool: String, CaseIterable {
    case pen, ellipse, rectangle, arrow, text, line

    var title: String {
        switch self {
        case .pen: return "Bút vẽ"
        case .ellipse: return "Khoanh tròn"
        case .rectangle: return "Chữ nhật"
        case .arrow: return "Mũi tên"
        case .text: return "Thêm chữ"
        case .line: return "Đường thẳng"
        }
    }

    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .ellipse: return "circle"
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .line: return "line.diagonal"
        }
    }
}

struct Mark: Equatable {
    var tool: Tool
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
    var text = ""
    var fontSize: CGFloat = 28

    var rect: CGRect {
        guard let first = points.first, let last = points.last else { return .zero }
        return CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                      width: abs(last.x - first.x), height: abs(last.y - first.y))
    }

    func draw() {
        guard let first = points.first, let last = points.last else { return }
        color.setStroke()
        color.setFill()
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        switch tool {
        case .pen:
            if points.count == 1 {
                NSBezierPath(ovalIn: CGRect(x: first.x - width / 2, y: first.y - width / 2,
                                          width: width, height: width)).fill()
                return
            }
            path.move(to: first)
            var start = first
            for index in 1..<points.count {
                let control = points[index - 1]
                let point = points[index]
                let midpoint = CGPoint(x: (control.x + point.x) / 2, y: (control.y + point.y) / 2)
                let incoming = CGPoint(x: control.x - start.x, y: control.y - start.y)
                let outgoing = CGPoint(x: point.x - control.x, y: point.y - control.y)
                let cross = abs(incoming.x * outgoing.y - incoming.y * outgoing.x)
                // Straight samples need no curve rasterization; keep deviation below a quarter pixel.
                if incoming.x * outgoing.x + incoming.y * outgoing.y >= 0,
                   cross <= 0.25 * hypot(point.x - start.x, point.y - start.y) {
                    path.line(to: midpoint)
                } else {
                    path.curve(to: midpoint,
                               controlPoint1: CGPoint(x: (start.x + 2 * control.x) / 3,
                                                      y: (start.y + 2 * control.y) / 3),
                               controlPoint2: CGPoint(x: (midpoint.x + 2 * control.x) / 3,
                                                      y: (midpoint.y + 2 * control.y) / 3))
                }
                start = midpoint
            }
            path.line(to: last)
        case .line:
            path.move(to: first)
            path.line(to: last)
        case .ellipse: path.appendOval(in: rect)
        case .rectangle: path.appendRect(rect)
        case .arrow:
            path.move(to: first)
            path.line(to: last)
            let angle = atan2(last.y - first.y, last.x - first.x)
            let head = min(max(width * 4, 16), hypot(last.x - first.x, last.y - first.y) * 0.45)
            for offset in [-CGFloat.pi / 6, CGFloat.pi / 6] {
                path.move(to: last)
                path.line(to: CGPoint(x: last.x - head * cos(angle + offset),
                                      y: last.y - head * sin(angle + offset)))
            }
        case .text:
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = fontSize * 0.15
            (text as NSString).draw(at: first, withAttributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ])
            return
        }
        path.stroke()
    }
}

enum ImageRenderer {
    static func draw(image: NSImage, size: CGSize, marks: [Mark]) {
        NSGraphicsContext.current?.shouldAntialias = true
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero,
                   operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        for mark in marks { mark.draw() }
    }

    static func png(image: NSImage, size: CGSize, marks: [Mark]) throws -> Data {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw EditorError.message("Không đủ bộ nhớ để xuất ảnh.")
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.cgContext.clear(CGRect(origin: .zero, size: size))
        context.cgContext.translateBy(x: 0, y: size.height)
        context.cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        draw(image: image, size: size, marks: marks)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw EditorError.message("Không thể mã hóa PNG. Hãy thử lại.")
        }
        return data
    }
}

enum EditorError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}

final class Editor: ObservableObject {
    static let imageRetentionInterval: TimeInterval = 180
    @Published private(set) var image: NSImage?
    @Published private(set) var pixelSize = CGSize.zero
    @Published private(set) var marks: [Mark] = []
    @Published var pending: Mark?
    /// Boxing a spot on a screenshot is the most common mark, so it's the default.
    @Published var tool: Tool = .rectangle
    @Published var color: NSColor = .systemRed
    @Published var lineWidth: CGFloat = 5
    @Published var fontSize: CGFloat = 28
    @Published var text = ""
    @Published var zoom: CGFloat = 1
    @Published var pan = CGPoint.zero
    @Published var status = "Sẵn sàng nhận ảnh từ clipboard"
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private var future: [Mark] = []
    private var savedMarks: [Mark] = []
    private(set) var cleanupTimer: Timer?

    var isDirty: Bool { marks != savedMarks }

    func scheduleCleanup() {
        cancelCleanup()
        guard image != nil else { return }
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: Self.imageRetentionInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearImage()
                self?.status = "Đã giải phóng ảnh sau 3 phút ẩn · Dán ảnh mới bằng ⌘V"
            }
        }
    }

    func cancelCleanup() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
    }

    func load(_ candidate: NSImage) throws {
        guard let cgImage = candidate.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw EditorError.message("Ảnh này không đọc được. Hãy chọn PNG hoặc JPEG khác.")
        }
        // shortcut: cap at 40 MP to bound native bitmap memory; use tiled rendering for larger images.
        guard cgImage.width > 0, cgImage.height > 0,
              cgImage.width <= 40_000_000 / cgImage.height else {
            throw EditorError.message("Ảnh vượt giới hạn 40 megapixel của bản thử. Hãy dùng ảnh nhỏ hơn.")
        }
        cancelCleanup()
        pixelSize = CGSize(width: cgImage.width, height: cgImage.height)
        image = NSImage(cgImage: cgImage, size: pixelSize)
        resetEdits()
        status = "Đã nhận ảnh · Chọn công cụ rồi vẽ trực tiếp"
    }

    func clearImage() {
        cancelCleanup()
        image = nil
        pixelSize = .zero
        text = ""
        resetEdits()
        status = "Đã xóa ảnh · Dán ảnh mới bằng ⌘V"
    }

    private func resetEdits() {
        marks = []
        savedMarks = []
        pending = nil
        future = []
        resetZoom()
        updateHistory()
    }

    func makeMark(at point: CGPoint) -> Mark {
        Mark(tool: tool, points: [point], color: color, width: lineWidth,
             text: text, fontSize: fontSize)
    }

    func resetZoom() {
        zoom = 1
        pan = .zero
    }

    func add(_ mark: Mark) {
        marks.append(mark)
        future.removeAll()
        updateHistory()
    }

    func undo() {
        pending = nil
        guard let mark = marks.popLast() else { return }
        future.append(mark)
        updateHistory()
    }

    func redo() {
        pending = nil
        guard let next = future.popLast() else { return }
        marks.append(next)
        updateHistory()
    }

    private func updateHistory() {
        canUndo = !marks.isEmpty
        canRedo = !future.isEmpty
    }

    func png() throws -> Data {
        guard let image else { throw EditorError.message("Hãy dán hoặc mở một ảnh trước.") }
        return try ImageRenderer.png(image: image, size: pixelSize, marks: marks)
    }

    func didCopy() {
        savedMarks = marks
        status = "Đã copy ảnh cùng nét vẽ · Dán bằng ⌘V vào ứng dụng khác"
    }

    func didSave() {
        savedMarks = marks
        status = "Đã lưu PNG · \(Int(pixelSize.width)) × \(Int(pixelSize.height)) px"
    }
}
