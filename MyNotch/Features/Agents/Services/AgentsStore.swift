import Foundation
import Observation

/// One Claude Code or Codex session, as scripts/agent-hook.py last wrote it.
nonisolated struct AgentSession: Identifiable, Hashable, Codable, Sendable {
    enum State: String, Codable, Sendable {
        case idle, working, waiting, done, error
    }

    var agent: String
    var session: String
    var cwd: String
    var state: State
    var detail: String?
    var prompt: String?
    var pid: Int32
    /// Started in an Orca pane.
    var orca: Bool
    var updated: TimeInterval

    var id: String { "\(agent)-\(session)" }

    /// "my-madison/ai-smoke3" for an Orca worktree, the folder name otherwise.
    var title: String {
        let parts = cwd.split(separator: "/")
        if let index = parts.firstIndex(of: "workspaces"), index > 0, parts[index - 1] == "orca", parts.count > index + 2 {
            return parts[(index + 1)...].joined(separator: "/")
        }
        return parts.last.map(String.init) ?? cwd
    }

    var updatedAt: Date { Date(timeIntervalSince1970: updated) }

    /// Needs you first, then busy, then the rest; newest first within each.
    static func ordered(_ sessions: [AgentSession]) -> [AgentSession] {
        let rank: [State: Int] = [.waiting: 0, .error: 1, .working: 2, .done: 3, .idle: 4]
        return sessions.sorted { (rank[$0.state]!, -$0.updated) < (rank[$1.state]!, -$1.updated) }
    }
}

/// Watches the folder the hook writes to, so the list changes the moment an agent does.
@Observable
final class AgentsStore {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/MyNotch/agents")

    private(set) var sessions: [AgentSession] = []
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?

    func start() {
        guard source == nil else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let fd = open(Self.folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        refresh()
    }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        var found: [AgentSession] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let session = try? JSONDecoder().decode(AgentSession.self, from: data) else { continue }
            // Closed without SessionEnd (pane killed, crash, Codex has no end hook): forget it.
            if kill(session.pid, 0) != 0, errno == ESRCH {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            found.append(session)
        }
        let ordered = AgentSession.ordered(found)
        if ordered != sessions { sessions = ordered }
    }
}
