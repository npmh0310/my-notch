import AppKit
import CoreServices

/// Scans on its own queue; only `onScreenshot` runs on the main queue.
nonisolated final class ScreenshotWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ScreenMark.screenshots")
    private var source: DispatchSourceFileSystemObject?
    private var known = Set<String>()
    private let directory: URL
    private let onScreenshot: @Sendable (URL) -> Void

    init(directory: URL, onScreenshot: @escaping @Sendable (URL) -> Void) {
        self.directory = directory
        self.onScreenshot = onScreenshot
    }

    static func screenshotDirectory() -> URL {
        let location = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        if let location, !location.isEmpty {
            return URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    static func isScreenshot(_ url: URL) -> Bool {
        let attribute = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard size > 0, size < 4096 else { return false }
        var bytes = [UInt8](repeating: 0, count: size)
        let count = getxattr(url.path, attribute, &bytes, size, 0, 0)
        guard count == size,
              let value = try? PropertyListSerialization.propertyList(from: Data(bytes), options: [], format: nil) as? Bool else { return false }
        return value
    }

    func start() -> Bool {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return false }
        known = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        source.setEventHandler { [weak self] in self?.scan() }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
        return true
    }

    private func scan() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let current = Set(names)
        let added = current.subtracting(known)
        known = current
        for name in added where !name.hasPrefix(".") && ["png", "jpg", "jpeg", "heic", "tiff", "tif"].contains((name as NSString).pathExtension.lowercased()) {
            let url = directory.appendingPathComponent(name)
            check(url, attempts: 8)
        }
    }

    private func check(_ url: URL, attempts: Int) {
        if Self.isScreenshot(url) {
            DispatchQueue.main.async { [onScreenshot] in onScreenshot(url) }
        } else if attempts > 1 {
            queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.check(url, attempts: attempts - 1) }
        }
    }

    deinit { source?.cancel() }
}
