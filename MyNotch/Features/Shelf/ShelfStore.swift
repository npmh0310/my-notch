import AppKit
import CoreImage
import Defaults
import Observation
import PDFKit
import UniformTypeIdentifiers
import Vision

extension Defaults.Keys {
    /// Paths on the shelf, newest first. The files stay where they are; the shelf only points at them.
    static let shelfPaths = Key<[String]>("shelfPaths", default: [])
    /// Put files that finish downloading on the shelf.
    static let shelfAddsDownloads = Key<Bool>("shelfAddsDownloads", default: true)
    /// Show download progress in the closed notch's left wing.
    static let wingDownloads = Key<Bool>("wingDownloads", default: true)
}

/// Files kept at hand: drop them on the notch, drag them out into any app.
@Observable
final class ShelfStore {
    struct Item: Identifiable, Hashable {
        let url: URL
        var id: String { url.path }
        var name: String { url.lastPathComponent }
        var kind: Kind { Kind(url) }
    }

    nonisolated enum Kind: String, CaseIterable, Identifiable {
        case all, image, video, pdf, folder, other

        var id: Self { self }

        var title: String {
            switch self {
            case .all: "Tất cả"
            case .image: "Ảnh"
            case .video: "Video"
            case .pdf: "PDF"
            case .folder: "Thư mục"
            case .other: "Khác"
            }
        }

        init(_ url: URL) {
            if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                self = .folder
                return
            }
            guard let type = UTType(filenameExtension: url.pathExtension) else { self = .other; return }
            if type.conforms(to: .image) { self = .image }
            else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
            else if type.conforms(to: .pdf) { self = .pdf }
            else { self = .other }
        }
    }

    private(set) var items: [Item] = []

    init() {
        items = Defaults[.shelfPaths]
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map(Item.init)
    }

    func add(_ urls: [URL]) {
        for url in urls.reversed() where url.isFileURL {
            items.removeAll { $0.url == url }
            items.insert(Item(url: url), at: 0)
        }
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0 == item }
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// Files that were moved or deleted since they were shelved drop off.
    func prune() {
        let kept = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if kept != items { items = kept; save() }
    }

    private func save() { Defaults[.shelfPaths] = items.map(\.url.path) }

    /// The newest files in ~/Downloads, newest first, skipping ones still downloading.
    nonisolated static func recentDownloads(in folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0],
                                            limit: Int = 40) -> [Item] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        func added(_ url: URL) -> Date {
            let values = try? url.resourceValues(forKeys: Set(keys))
            return values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
        }
        return urls
            .filter { DownloadsWatcher.finalURL($0) == $0 }
            .map { ($0, added($0)) }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { Item(url: $0.0) }
    }

    // MARK: - Actions (results land beside the original and on the shelf)

    enum ActionError: LocalizedError {
        case unreadable, failed(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: "Không đọc được file này."
            case .failed(let detail): detail
            }
        }
    }

    /// The image re-encoded as `type` (JPEG, PNG, HEIC); `maxPixels` also scales it down.
    func convert(_ item: Item, to type: UTType, maxPixels: Int? = nil, quality: Double = 0.85) throws {
        let url = item.url
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ActionError.unreadable }
        let image: CGImage?
        if let maxPixels {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image, let ext = type.preferredFilenameExtension else { throw ActionError.unreadable }
        let suffix = maxPixels.map { "-\($0)px" } ?? ""
        let target = Self.uniqueURL(url.deletingPathExtension().lastPathComponent + suffix, ext: ext,
                                    in: url.deletingLastPathComponent())
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else {
            throw ActionError.failed("macOS không ghi được định dạng \(ext.uppercased()).")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ActionError.failed("Ghi file thất bại.") }
        add([target])
    }

    /// `name.zip` beside the file or folder.
    func zip(_ item: Item) async throws {
        let url = item.url
        let target = Self.uniqueURL(url.deletingPathExtension().lastPathComponent, ext: "zip", in: url.deletingLastPathComponent())
        let result = try await ShellRunner.run("/usr/bin/ditto", arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent",
                                                                           url.path, target.path], timeout: .seconds(300))
        guard result.succeeded else { throw ActionError.failed("Nén ZIP thất bại.") }
        add([target])
    }

    /// Renames the file in place; the shelf follows it. Returns the new location.
    @discardableResult
    func rename(_ item: Item, to name: String) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { throw ActionError.failed("Tên này không dùng được.") }
        let target = item.url.deletingLastPathComponent().appendingPathComponent(name)
        guard target != item.url else { return target }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw ActionError.failed("Đã có file tên \(name).") }
        try FileManager.default.moveItem(at: item.url, to: target)
        if let i = items.firstIndex(of: item) { items[i] = Item(url: target); save() }
        return target
    }

    /// `name-tách-nền.png` beside the image: the subject kept, the background transparent (Vision, on device).
    func removeBackground(_ item: Item) async throws {
        let url = item.url
        let target = Self.uniqueURL(url.deletingPathExtension().lastPathComponent + "-tách-nền", ext: "png", in: url.deletingLastPathComponent())
        try await Task.detached { try Self.cutOut(url, to: target) }.value
        add([target])
    }

    nonisolated static func cutOut(_ url: URL, to target: URL) throws {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { throw ActionError.unreadable }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ActionError.failed("Không tìm thấy chủ thể nào trong ảnh.")
        }
        let masked = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        try CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: masked), to: target, format: .RGBA8,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// The PDFs one after another in `Gộp <first>.pdf` beside the first.
    func merge(_ items: [Item]) throws {
        guard let first = items.first else { return }
        let target = Self.uniqueURL("Gộp " + first.url.deletingPathExtension().lastPathComponent, ext: "pdf",
                                    in: first.url.deletingLastPathComponent())
        try Self.mergePDFs(items.map(\.url), into: target)
        add([target])
    }

    nonisolated static func mergePDFs(_ urls: [URL], into target: URL) throws {
        let merged = PDFDocument()
        for url in urls {
            guard let document = PDFDocument(url: url) else { throw ActionError.failed("Không đọc được \(url.lastPathComponent).") }
            for index in 0..<document.pageCount {
                if let page = document.page(at: index)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
            }
        }
        guard merged.write(to: target) else { throw ActionError.failed("Ghi file PDF thất bại.") }
    }

    /// File URLs on the clipboard: pasting in Finder copies the files, in Slack or Mail attaches them.
    nonisolated static func copyFiles(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    /// "photo.jpg", then "photo 2.jpg", "photo 3.jpg" … so nothing is overwritten.
    nonisolated static func uniqueURL(_ base: String, ext: String, in folder: URL,
                                      exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while exists(url.path) {
            url = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
