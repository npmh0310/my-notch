import SwiftUI

/// Everything about one listener: which project, which process, and what to do with it.
struct PortDetailView: View {
    let store: PortsStore
    let portID: ListeningPort.ID
    let onBack: () -> Void

    @State private var confirmingStop = false
    @State private var stopFailed = false

    var body: some View {
        if let port = store.port(id: portID) {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                header(port)
                info(port)
                Spacer(minLength: 0)
                if port.isOwnedByCurrentUser { stopControl(port) }
            }
        } else {
            EmptyState(symbol: "checkmark.circle", title: "Tiến trình đã dừng",
                       message: "Không còn gì lắng nghe ở port này.")
        }
    }

    // MARK: - Sections

    /// ":4011" with the ways to open it on the right, then "boidat › backend" and its tags.
    private func header(_ port: ListeningPort) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .center, spacing: DS.Space.s) {
                Text(verbatim: ":\(port.port)").font(DS.Typography.display)
                Spacer(minLength: DS.Space.s)
                openIcons(port)
            }
            Text(title(port)).font(DS.Typography.title).lineLimit(1).truncationMode(.middle)
            HStack(spacing: DS.Space.xs) {
                if let framework = port.project?.framework { StatusBadge(text: framework) }
                StatusBadge(text: port.isExposed ? "LAN" : "Chỉ máy này", tint: port.isExposed ? DS.Palette.warning : .secondary)
            }
        }
    }

    private func title(_ port: ListeningPort) -> String {
        guard let project = port.project else { return port.displayName }
        return project.subpath.map { "\(project.name) › \($0)" } ?? project.name
    }

    /// Only what you act on; the folder, command and bound addresses are in the hover help.
    private func info(_ port: ListeningPort) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if port.category == .service {
                InfoRow(label: "Địa chỉ", value: "localhost:\(port.port)")
            } else {
                InfoRow(label: "URL", value: port.url.absoluteString)
            }
            if let branch = port.project?.branch { InfoRow(label: "Nhánh", value: branch) }
            InfoRow(label: "Tiến trình", value: "\(port.processName) · PID \(port.pid)")
                .help(port.command ?? "")
            InfoRow(label: "Đã chạy", value: [port.elapsed.map { RelativeTime.shortDuration($0) }, usage(port)]
                .compactMap { $0 }.joined(separator: " · "), copyable: false)
                .help("Lắng nghe trên " + port.addresses.joined(separator: ", "))
        }
    }

    @ViewBuilder private func openIcons(_ port: ListeningPort) -> some View {
        let folder = port.project?.packagePath ?? port.workingDirectory.flatMap { $0 == "/" ? nil : $0 }
        // Databases and other services don't speak HTTP and have no source to edit.
        let isService = port.category == .service
        HStack(spacing: DS.Space.xxs) {
            if !isService {
                IconButton(symbol: "safari", help: "Mở \(port.url.absoluteString)", tint: .primary) { Launcher.openURL(port.url) }
            }
            if let folder {
                if !isService {
                    IconButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Mở trong \(Launcher.editorName)", tint: .primary) {
                        Launcher.openInEditor(port.project?.root ?? folder)
                    }
                }
                IconButton(symbol: "terminal", help: "Mở Terminal ở thư mục này", tint: .primary) { Launcher.openInTerminal(folder) }
                IconButton(symbol: "folder", help: "Hiện trong Finder · \(Launcher.abbreviate(folder))", tint: .primary) {
                    Launcher.revealInFinder(folder)
                }
            }
        }
    }

    /// Two-step stop instead of an alert: alerts would steal focus from the menu-like panel.
    @ViewBuilder private func stopControl(_ port: ListeningPort) -> some View {
        if confirmingStop {
            HStack(spacing: DS.Space.xs) {
                Text("Stop \(port.processName)?")
                    .font(DS.Typography.caption)
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { confirmingStop = false }
                    .controlSize(.small)
                    .clickableCursor()
                Button("Stop", role: .destructive) {
                    Task {
                        stopFailed = !(await store.kill(port))
                        confirmingStop = false
                    }
                }
                .controlSize(.small)
                .clickableCursor()
                .keyboardShortcut(.defaultAction)
                Button("Force") {
                    Task {
                        stopFailed = !(await store.kill(port, force: true))
                        confirmingStop = false
                    }
                }
                .controlSize(.small)
                .clickableCursor()
                .help("Send SIGKILL: stops immediately, without cleanup")
            }
        } else {
            ActionButton(title: stopFailed ? "Không dừng được, thử lại" : "Dừng tiến trình", symbol: "stop.circle", role: .destructive) {
                confirmingStop = true
            }
        }
    }

    private func usage(_ port: ListeningPort) -> String {
        var parts: [String] = []
        if let bytes = port.memoryBytes {
            parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory))
        }
        if let cpu = port.cpuPercent {
            parts.append(String(format: "CPU %.1f%%", cpu))
        }
        return parts.isEmpty ? "–" : parts.joined(separator: " · ")
    }
}
