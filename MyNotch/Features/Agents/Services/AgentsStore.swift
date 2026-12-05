import Foundation
import Observation

/// One Claude Code or Codex session, as scripts/agent-hook.py last wrote it.
nonisolated struct AgentSession: Identifiable, Hashable, Codable, Sendable {
    enum State: String, Codable, Sendable {
        case idle, working, waiting, done, error
    }

    /// One tool call: "Bash" on "make test".
    struct Step: Hashable, Codable, Sendable {
        var tool: String
        var target: String?
        var at: TimeInterval
    }

    var agent: String
    var session: String
    var cwd: String
    var state: State
    var detail: String?
    var prompt: String?
    var pid: Int32
    /// Started in an Orca pane.
    var orca: Bool?
    var updated: TimeInterval
    /// "claude-opus-5-5", "gpt-6.1"; missing in files from before the hook recorded it.
    var model: String?
    /// Tool calls since the current request, oldest first (the hook keeps the last 40).
    var steps: [Step]?
    /// The agent's final reply, once it is done.
    var result: String?
    /// Login email the agent runs as (Orca gives each account its own config folder).
    var account: String?
    /// ai-worker task kind ("impl"); nil outside ai-worker.
    var kind: String?
    /// ai-worker dispatch id; nil outside ai-worker.
    var dispatch: String?

    /// What the row shows: the request, or what it is doing when there is none yet.
    var headline: String { prompt ?? detail ?? "Phiên mới" }

    /// "opus-5-5" for "claude-opus-5-5".
    var shortModel: String? { model.map { $0.hasPrefix("claude-") ? String($0.dropFirst(7)) : $0 } }

    var id: String { "\(agent)-\(session)" }

    /// "tp" for the email the AI tab knows as tp (`names`: email → name), the part before "@" otherwise.
    static func accountName(_ email: String, names: [String: String]) -> String {
        names[email] ?? email.split(separator: "@").first.map(String.init) ?? email
    }

    /// "my-madison/ai-smoke3" for an Orca or ai-worker worktree, the folder name otherwise.
    var title: String { worktree.map { "\(project)/\($0)" } ?? project }

    /// The repo: "my-madison" for ~/orca/workspaces/my-madison/ai-smoke3 or, for an ai-worker session,
    /// <parent>/my-madison.wt/ai-smoke3; the folder name otherwise.
    var project: String { worktreeParts?.project ?? cwd.split(separator: "/").last.map(String.init) ?? cwd }

    /// The Orca or ai-worker worktree ("ai-smoke3"); nil when the agent runs in the repo folder itself.
    var worktree: String? { worktreeParts?.worktree }

    private var worktreeParts: (project: String, worktree: String)? {
        let parts = cwd.split(separator: "/")
        // ai-worker: <parent>/<repo>.wt/<slug>[/subfolder]; needs a dispatch, as a plain repo may sit under "x.wt".
        if dispatch != nil, let index = parts.lastIndex(where: { $0.hasSuffix(".wt") && $0.count > 3 }), parts.count > index + 1 {
            return (String(parts[index].dropLast(3)), String(parts[index + 1]))
        }
        guard let index = parts.firstIndex(of: "workspaces"), index > 0, parts[index - 1] == "orca", parts.count > index + 2 else { return nil }
        return (String(parts[index + 1]), parts[(index + 2)...].joined(separator: "/"))
    }

    var updatedAt: Date { Date(timeIntervalSince1970: updated) }

    /// Needs you first, then busy, then the rest; newest first within each.
    static func ordered(_ sessions: [AgentSession]) -> [AgentSession] {
        let rank: [State: Int] = [.waiting: 0, .error: 1, .working: 2, .done: 3, .idle: 4]
        return sessions.sorted { (rank[$0.state]!, -$0.updated) < (rank[$1.state]!, -$1.updated) }
    }

    /// Sessions that just became waiting or done compared with `previous` (state by session id).
    static func arrivals(from previous: [String: State], to sessions: [AgentSession]) -> [AgentSession] {
        sessions.filter { [.waiting, .done].contains($0.state) && previous[$0.id] != $0.state }
    }
}

/// One checkout from `git worktree list --porcelain`; the first one listed is the repo itself.
nonisolated struct GitWorktree: Hashable, Sendable {
    let path: String
    /// "npmh310/agents-wing"; nil for a detached HEAD.
    let branch: String?
    let isMain: Bool

    static func parse(porcelain: String) -> [GitWorktree] {
        porcelain.components(separatedBy: "\n\n").enumerated().compactMap { index, block in
            let lines = block.split(separator: "\n")
            guard let path = lines.first(where: { $0.hasPrefix("worktree ") })?.dropFirst(9), !lines.contains("bare") else { return nil }
            let ref = lines.first { $0.hasPrefix("branch ") }?.dropFirst(7)
            let branch = ref.map { $0.hasPrefix("refs/heads/") ? String($0.dropFirst(11)) : String($0) }
            return GitWorktree(path: String(path), branch: branch, isMain: index == 0)
        }
    }
}

/// A checkout and the agents working in it.
nonisolated struct WorktreeNode: Identifiable, Hashable, Sendable {
    let path: String
    let branch: String?
    let isMain: Bool
    var sessions: [AgentSession] = []

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    /// The most urgent state among its agents; nil without any.
    var state: AgentSession.State? { AgentSession.ordered(sessions).first?.state }
}

/// A repo: its main checkout first, then the worktrees made from it (Orca's).
nonisolated struct RepoNode: Identifiable, Hashable, Sendable {
    var worktrees: [WorktreeNode]

    var id: String { worktrees[0].path }
    var name: String { worktrees[0].name }
    var main: WorktreeNode { worktrees[0] }
    var children: ArraySlice<WorktreeNode> { worktrees.dropFirst() }
    var sessionCount: Int { worktrees.reduce(0) { $0 + $1.sessions.count } }
    private var sessions: [AgentSession] { worktrees.flatMap(\.sessions) }
    /// How many agents are in each state; states without agents are absent.
    var counts: [AgentSession.State: Int] { sessions.reduce(into: [:]) { $0[$1.state, default: 0] += 1 } }
    /// Account emails in use, sorted so the row doesn't reshuffle.
    var accounts: [String] { Set(sessions.compactMap(\.account)).sorted() }

    /// Each session goes to the checkout holding its folder (the deepest match, so a subfolder counts);
    /// a folder outside git becomes a repo of its own. Repos without agents are left out.
    static func build(sessions: [AgentSession], worktrees lists: [[GitWorktree]]) -> [RepoNode] {
        var repos: [RepoNode] = []
        for list in lists where !list.isEmpty && !repos.contains(where: { $0.id == list[0].path }) {
            repos.append(RepoNode(worktrees: list.map { WorktreeNode(path: $0.path, branch: $0.branch, isMain: $0.isMain) }))
        }
        for session in AgentSession.ordered(sessions) {
            var best: (repo: Int, tree: Int, length: Int)?
            for (r, repo) in repos.enumerated() {
                for (t, tree) in repo.worktrees.enumerated()
                where (session.cwd == tree.path || session.cwd.hasPrefix(tree.path + "/")) && tree.path.count > (best?.length ?? -1) {
                    best = (r, t, tree.path.count)
                }
            }
            if let best {
                repos[best.repo].worktrees[best.tree].sessions.append(session)
            } else {
                repos.append(RepoNode(worktrees: [WorktreeNode(path: session.cwd, branch: nil, isMain: true, sessions: [session])]))
            }
        }
        // By name, so a busy project doesn't make the others jump around.
        return repos.filter { $0.sessionCount > 0 }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Watches the folder the hook writes to, so the list changes the moment an agent does.
@Observable
final class AgentsStore {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/MyNotch/agents")

    private(set) var sessions: [AgentSession] = []
    /// `sessions` arranged by repo and checkout, for the Agents tab.
    private(set) var tree: [RepoNode] = []
    /// Email → the name the AI tab gives that Claude account ("tp", "hoang").
    private(set) var accountNames: [String: String] = [:]
    /// `git worktree list` per agent folder; [] outside git. Filled once per new folder and on `refreshWorktrees`.
    @ObservationIgnored private var worktreesByCwd: [String: [GitWorktree]] = [:]
    @ObservationIgnored var onUpdate: (() -> Void)?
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
        loadAccountNames()
        refresh()
        onUpdate?() // Even when nothing is there: the first scan is the baseline for notifications.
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
        let newFolders = Set(ordered.map(\.cwd)).subtracting(worktreesByCwd.keys)
        if !newFolders.isEmpty { Task { await loadWorktrees(Array(newFolders)) } }
        guard ordered != sessions else { return }
        sessions = ordered
        rebuildTree()
        onUpdate?()
    }

    /// Picks up worktrees added or removed since; the Agents tab runs it every 15 s while open.
    func refreshWorktrees() async {
        loadAccountNames()
        await loadWorktrees(Array(Set(sessions.map(\.cwd))))
    }

    private func loadWorktrees(_ folders: [String]) async {
        for folder in folders {
            // Marked first so the folder watch firing again meanwhile doesn't start a second scan.
            if worktreesByCwd[folder] == nil { worktreesByCwd[folder] = [] }
            let result = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "worktree", "list", "--porcelain"])
            worktreesByCwd[folder] = result?.succeeded == true ? GitWorktree.parse(porcelain: result?.stdout ?? "") : []
        }
        rebuildTree()
    }

    private func loadAccountNames() {
        let pairs = ClaudeAccountDiscovery.discover().compactMap { info in info.email.map { ($0, info.account.name) } }
        let names = Dictionary(pairs) { first, _ in first }
        if names != accountNames { accountNames = names }
    }

    private func rebuildTree() {
        let built = RepoNode.build(sessions: sessions, worktrees: Array(worktreesByCwd.values))
        if built != tree { tree = built }
    }
}
