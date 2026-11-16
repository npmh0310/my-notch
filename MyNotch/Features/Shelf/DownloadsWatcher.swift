import AppKit
import Observation

/// Downloads in progress in ~/Downloads, from the file progress browsers publish (Safari,
/// Chrome and AirDrop do; Finder shows the same bar on the file). Nothing reads the files.
@Observable
final class DownloadsWatcher {
    struct Download: Identifiable, Equatable {
        let id: ObjectIdentifier
        var name: String
        var fraction: Double
        /// Bytes per second, when the browser reports it.
        var speed: Int?
    }

    private(set) var active: [Download] = []
    /// A download finished: the file's final URL.
    @ObservationIgnored var onFinished: ((URL) -> Void)?

    @ObservationIgnored private var subscriber: Any?
    @ObservationIgnored private var observations: [ObjectIdentifier: NSKeyValueObservation] = [:]

    /// The download nearest to done, for the notch wing.
    var headline: Download? { active.max { $0.fraction < $1.fraction } }

    func start() {
        guard subscriber == nil else { return }
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        // The handler runs on Foundation's queue; everything it touches is hopped to the main actor.
        subscriber = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            let box = ProgressBox(progress)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.track(box.progress) } }
            return {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(box.progress) } }
            }
        }
    }

    private func track(_ progress: Progress) {
        let id = ObjectIdentifier(progress)
        let box = ProgressBox(progress)
        observations[id] = progress.observe(\.fractionCompleted) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(box.progress) } }
        }
        update(progress)
    }

    private func update(_ progress: Progress) {
        let item = Download(id: ObjectIdentifier(progress), name: Self.displayName(progress.fileURL),
                            fraction: max(0, min(1, progress.fractionCompleted)), speed: progress.throughput)
        if let index = active.firstIndex(where: { $0.id == item.id }) {
            if active[index] != item { active[index] = item }
        } else {
            active.append(item)
        }
    }

    private func finish(_ progress: Progress) {
        let id = ObjectIdentifier(progress)
        observations[id] = nil
        active.removeAll { $0.id == id }
        guard !progress.isCancelled, progress.fractionCompleted >= 0.99, let url = progress.fileURL else { return }
        // Browsers rename "x.crdownload" / "x.download" to "x" right after; look once it has settled.
        let final = Self.finalURL(url)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                if FileManager.default.fileExists(atPath: final.path) { self?.onFinished?(final) }
            }
        }
    }

    /// The name without the browser's in-progress extension.
    nonisolated static func finalURL(_ url: URL) -> URL {
        ["crdownload", "download", "part", "partial"].contains(url.pathExtension.lowercased())
            ? url.deletingPathExtension() : url
    }

    nonisolated static func displayName(_ url: URL?) -> String {
        url.map { finalURL($0).lastPathComponent } ?? "Đang tải…"
    }

    /// "3,2 MB/s".
    nonisolated static func speedText(_ bytesPerSecond: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }
}

/// Progress isn't Sendable; it is only read on the main actor after the hop.
private struct ProgressBox: @unchecked Sendable {
    let progress: Progress
    init(_ progress: Progress) { self.progress = progress }
}
