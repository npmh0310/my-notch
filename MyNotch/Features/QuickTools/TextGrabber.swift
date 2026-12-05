import AppKit
import Vision

/// Drag a region of the screen (macOS's own `screencapture -i`), read its text with Vision, on device.
final class TextGrabber {
    var onGrab: ((String) -> Void)?
    var onEmpty: (() -> Void)?
    private var running = false

    func grab() {
        guard !running else { return }
        running = true
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mynotch-ocr-\(UUID().uuidString).png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i drag a region (Space switches to a window, Esc cancels: no file), -x no sound.
        process.arguments = ["-i", "-x", file.path]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(file) } }
        }
        do { try process.run() } catch { running = false }
    }

    private func finish(_ file: URL) {
        Task {
            defer { try? FileManager.default.removeItem(at: file); running = false }
            // No file: the user pressed Esc.
            guard let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let text = (try? await Self.recognize(image)) ?? ""
            if text.isEmpty { onEmpty?() } else { onGrab?(text) }
        }
    }

    /// Lines top to bottom; Vietnamese first so diacritics survive, English for code and UI text.
    nonisolated static func recognize(_ image: CGImage) async throws -> String {
        try await Task.detached {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["vi-VT", "en-US"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }
}
