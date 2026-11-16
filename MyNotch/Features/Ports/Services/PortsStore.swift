import Darwin
import Defaults
import Foundation
import Observation

/// Current listeners plus the actions that change them.
@Observable
final class PortsStore {
    private(set) var ports: [ListeningPort] = []
    private(set) var errorMessage: String?
    private(set) var hasLoaded = false

    func refresh() async {
        do {
            ports = try await PortScanner.scan()
            errorMessage = nil
            let recents = Self.remember(ports, in: Defaults[.recentPorts])
            if recents != Defaults[.recentPorts] { Defaults[.recentPorts] = recents }
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    /// SIGTERM first so dev servers can shut down cleanly; `force` sends SIGKILL.
    @discardableResult
    func kill(_ port: ListeningPort, force: Bool = false) async -> Bool {
        guard port.isOwnedByCurrentUser else { return false }
        let sent = Darwin.kill(port.pid, force ? SIGKILL : SIGTERM) == 0
        // Give the process a moment to release the socket before rescanning.
        try? await Task.sleep(for: .milliseconds(600))
        await refresh()
        return sent
    }

    /// Recent project servers that aren't listening now, newest first.
    var stopped: [RecentPort] {
        let running = Set(ports.compactMap { port in port.project.map { "\($0.packagePath):\(port.port)" } })
        return Defaults[.recentPorts].filter {
            $0.framework != nil && !running.contains($0.id) && FileManager.default.fileExists(atPath: $0.folder)
        }
    }

    /// Runs each server's start command in iTerm; the next scan picks the ports up.
    /// One after another so they all land in the same tab as split panes.
    func start(_ recents: [RecentPort]) {
        Task {
            for recent in recents {
                await TerminalLauncher.openTab(at: recent.folder, running: recent.command)
            }
        }
    }

    /// Adds newly seen project servers and bumps `lastSeen` at most once a minute, so
    /// UserDefaults isn't written on every scan.
    nonisolated static func remember(_ ports: [ListeningPort], in recents: [RecentPort], now: Date = .now, limit: Int = 8) -> [RecentPort] {
        var recents = recents
        for port in ports where port.category == .project {
            guard let project = port.project else { continue }
            let id = "\(project.packagePath):\(port.port)"
            if let index = recents.firstIndex(where: { $0.id == id }) {
                if now.timeIntervalSince(recents[index].lastSeen) > 60 { recents[index].lastSeen = now }
                continue
            }
            // package.json `dev`/`start:dev`/`start` beats the raw process command, which for
            // Node is the child server (`next-server`), not what the user typed.
            guard let command = ProjectsStore.startCommand(at: project.packagePath, scripts: ["dev", "start:dev", "start"]) ?? port.command else { continue }
            recents.append(RecentPort(port: port.port, name: project.name, folder: project.packagePath,
                                      subpath: project.subpath, framework: project.framework,
                                      command: command, lastSeen: now))
        }
        return Array(recents.sorted { $0.lastSeen > $1.lastSeen }.prefix(limit))
    }

    func port(id: ListeningPort.ID) -> ListeningPort? {
        ports.first { $0.id == id }
    }
}
