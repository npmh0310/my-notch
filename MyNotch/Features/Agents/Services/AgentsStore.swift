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
    /// Config dir the agent runs with ("/Users/me/.codex-ngph"): its account, and the AI tab's key for its quota.
    var profile: String?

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

/// A command the hook holds until you answer: <agents>/approvals/<id>.json, answered by <id>.decision.
nonisolated struct ApprovalRequest: Identifiable, Hashable, Codable, Sendable {
    enum Level: String, Codable, Sendable { case danger, unknown }
    enum Choice: String, Sendable { case allow, deny, always }

    var id: String
    var session: String
    var dispatch: String?
    var agent: String
    var account: String?
    var cwd: String
    var command: String
    var level: Level
    var reason: String
    var at: TimeInterval

    /// "Luôn cho phép" saves a command prefix, so only for commands that are merely unknown.
    var choices: [Choice] { level == .unknown ? [.allow, .deny, .always] : [.allow, .deny] }

    /// The hook gives up after 600 s; older files are leftovers of a killed hook.
    static let maxAge: TimeInterval = 610

    /// Readable, recent requests, oldest first; broken files are skipped.
    static func load(in folder: URL, now: Date = .now) -> [ApprovalRequest] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(ApprovalRequest.self, from: Data(contentsOf: $0)) }
            .filter { now.timeIntervalSince1970 - $0.at <= maxAge }
            .sorted { $0.at < $1.at }
    }

    /// Writes <id>.decision (temp file, then rename, so the hook never reads half a word); false when the choice isn't offered.
    @discardableResult
    func decide(_ choice: Choice, in folder: URL) -> Bool {
        guard choices.contains(choice) else { return false }
        let temp = folder.appending(path: "\(id).decision.tmp")
        let target = folder.appending(path: "\(id).decision")
        do {
            try Data(choice.rawValue.utf8).write(to: temp)
            // rename(2): atomic, and works whether or not the target exists yet.
            guard rename(temp.path, target.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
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
    /// ai-worker's state folder and log (~/.local/state/ai, ~/.config/ai).
    static let factoryState = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/state/ai")
    static let factoryConfig = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/ai")
    /// ai-worker dispatches running now, then those ended in the last 2 hours.
    private(set) var dispatches: [FactoryDispatch] = []
    /// MAX_WORKERS from accounts.env (ai-worker's default 2 when unset).
    private(set) var maxWorkers = 2
    /// Commands waiting for your answer (<folder>/approvals).
    private(set) var approvals: [ApprovalRequest] = []
    static let approvalsFolder = folder.appending(path: "approvals")
    @ObservationIgnored private var approvalsSource: DispatchSourceFileSystemObject?
    @ObservationIgnored private var factorySource: DispatchSourceFileSystemObject?
    /// Per main checkout: branch and uncommitted diff (git), PLAN.md progress and last gate (<repo>/.git/ai).
    private(set) var repoStatus: [String: RepoStatus] = [:]
    private(set) var projectFiles: [String: ProjectFiles] = [:]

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
        try? FileManager.default.createDirectory(at: Self.approvalsFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        approvalsSource = Self.watch(Self.approvalsFolder) { [weak self] in self?.refreshApprovals() }
        factorySource = Self.watch(Self.factoryState.appending(path: "active")) { [weak self] in self?.refresh() }
        loadAccountNames()
        refresh()
        onUpdate?() // Even when nothing is there: the first scan is the baseline for notifications.
    }

    func refreshApprovals() {
        let found = ApprovalRequest.load(in: Self.approvalsFolder)
        guard found != approvals else { return }
        approvals = found
        onUpdate?()
    }

    func decide(_ request: ApprovalRequest, _ choice: ApprovalRequest.Choice) {
        guard request.decide(choice, in: Self.approvalsFolder) else { return }
        approvals.removeAll { $0.id == request.id }
        onUpdate?()
    }

    func refresh() {
        refreshApprovals()
        loadDispatches()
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
        let newFolders = Set(ordered.map(\.cwd) + dispatches.compactMap(\.worktree)).subtracting(worktreesByCwd.keys)
        loadProjectFiles()
        if !newFolders.isEmpty { Task { await loadWorktrees(Array(newFolders)) } }
        guard ordered != sessions else { return }
        sessions = ordered
        rebuildTree()
        onUpdate?()
    }

    /// Picks up worktrees added or removed since; the Agents tab runs it every 15 s while open.
    func refreshWorktrees() async {
        loadAccountNames()
        await loadWorktrees(Array(Set(sessions.map(\.cwd) + dispatches.compactMap(\.worktree))))
        await loadRepoStatus(Array(roots))
    }

    private func loadWorktrees(_ folders: [String]) async {
        for folder in folders {
            // Marked first so the folder watch firing again meanwhile doesn't start a second scan.
            if worktreesByCwd[folder] == nil { worktreesByCwd[folder] = [] }
            let result = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "worktree", "list", "--porcelain"])
            worktreesByCwd[folder] = result?.succeeded == true ? GitWorktree.parse(porcelain: result?.stdout ?? "") : []
        }
        rebuildTree()
        loadProjectFiles()
        await loadRepoStatus(Array(roots.subtracting(repoStatus.keys)))
    }

    /// Main checkouts of every repo an agent works in.
    private var roots: Set<String> { Set(worktreesByCwd.values.compactMap { $0.first?.path }) }

    /// Branch and uncommitted change of each main checkout; on open and every 15 s while the tab shows.
    private func loadRepoStatus(_ folders: [String]) async {
        for folder in folders {
            let branch = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "branch", "--show-current"])
            let diff = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "diff", "HEAD", "--shortstat"])
            // New files are uncommitted change too; diff HEAD leaves them out.
            let new = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "ls-files", "--others", "--exclude-standard"])
            var stat = DiffStat(shortstat: diff?.stdout ?? "")
            let newFiles = new?.stdout.split(separator: "\n").count ?? 0
            if newFiles > 0 { stat = DiffStat(files: (stat?.files ?? 0) + newFiles, added: stat?.added ?? 0, removed: stat?.removed ?? 0) }
            let git = RepoStatus(branch: branch?.stdout.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, diff: stat)
            if repoStatus[folder] != git { repoStatus[folder] = git }
        }
    }

    /// PLAN.md progress and the last gate run of each repo, from <repo>/.git/ai (small files: read on every refresh).
    private func loadProjectFiles() {
        var files: [String: ProjectFiles] = [:]
        for folder in roots {
            let ai = URL(fileURLWithPath: folder).appending(path: ".git/ai")
            let plan = (try? String(contentsOf: ai.appending(path: "PLAN.md"), encoding: .utf8)).flatMap(PlanProgress.init(markdown:))
            let gate = (try? String(contentsOf: ai.appending(path: "gate.log"), encoding: .utf8)).flatMap(GateRun.init(log:))
            files[folder] = ProjectFiles(plan: plan, gate: gate)
        }
        if files != projectFiles { projectFiles = files }
    }

    /// Agents grouped by repo for the Agents tab, the repo needing you first.
    var projects: [ProjectSummary] {
        ProjectSummary.build(items: items, root: { [worktreesByCwd] path in worktreesByCwd[path]?.first?.path },
                             git: repoStatus, files: projectFiles)
    }

    /// Sessions and dispatches as the Agents tab lists them.
    var items: [AgentItem] {
        AgentItem.build(sessions: sessions, dispatches: dispatches).map { item in
            var item = item
            item.emailName = item.session?.account.flatMap { accountNames[$0] }
            item.approvals = approvals.filter { ($0.dispatch != nil && $0.dispatch == item.dispatch?.id) || $0.session == item.session?.session }
            return item
        }
    }

    /// Brings the agent's terminal forward: its tmux window when ai-worker started it, else just the terminal app.
    func openTerminal(for item: AgentItem) {
        if let dispatch = item.dispatch, dispatch.window != nil { return focus(dispatch) }
        Launcher.activateTerminal()
    }

    /// The hook session of a dispatch's worker, for its live state and step.
    func session(of dispatch: FactoryDispatch) -> AgentSession? {
        sessions.first { $0.dispatch == dispatch.id }
    }

    /// Brings the dispatch's tmux window forward (iTerm2 shows it as a tab under `tmux -CC`).
    func focus(_ dispatch: FactoryDispatch) {
        guard let window = dispatch.window else { return }
        Task {
            _ = try? await ShellRunner.run("/usr/bin/env", arguments: ["tmux", "select-window", "-t", window])
            Launcher.activateTerminal()
        }
    }

    private func loadDispatches() {
        let fm = FileManager.default
        let active = Self.factoryState.appending(path: "active")
        var live: [FactoryDispatch] = []
        for url in (try? fm.contentsOfDirectory(at: active, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix("w") {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let started = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .now
            var dispatch = FactoryDispatch.parse(id: url.lastPathComponent, active: text, startedAt: started)
            dispatch.outcome = result(of: dispatch.id)
            // The launcher writes the CLI's exit code when it ends; active/<id> stays until ai-worker next reaps it.
            let status = Self.factoryState.appending(path: "status/\(dispatch.id)")
            if let code = (try? String(contentsOf: status, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) {
                dispatch.isLive = false
                dispatch.outcome = code == "0" ? dispatch.outcome ?? "exited" : "failed:\(code)"
            }
            live.append(dispatch)
        }
        let liveIDs = Set(live.map(\.id))
        let ended = FactoryDispatch.ended(logFile: Self.factoryConfig.appending(path: "dispatch-log.csv"), since: .now.addingTimeInterval(-2 * 3600))
            .filter { !liveIDs.contains($0.id) }
            .map { dispatch in
                var d = dispatch
                // The CLI's exit code wins over a RESULT it wrote before failing.
                if d.outcome?.hasPrefix("failed") != true { d.outcome = result(of: d.id) ?? d.outcome }
                d.worktree = (try? String(contentsOf: Self.factoryState.appending(path: "run/\(d.id).wt"), encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return d
            }
        let all = live.sorted { $0.startedAt > $1.startedAt } + ended
        if all != dispatches { dispatches = all }
        let env = (try? String(contentsOf: Self.factoryConfig.appending(path: "accounts.env"), encoding: .utf8)) ?? ""
        let line = env.split(separator: "\n").last { $0.hasPrefix("MAX_WORKERS=") }
        let max = line.flatMap { Int($0.filter(\.isNumber)) } ?? 2
        if max != maxWorkers { maxWorkers = max }
    }

    /// The RESULT word of a dispatch's result file, when it wrote one.
    private func result(of id: String) -> String? {
        let url = Self.factoryState.appending(path: "results/\(id).md")
        return (try? String(contentsOf: url, encoding: .utf8)).flatMap(FactoryDispatch.resultWord)
    }

    private static func watch(_ folder: URL, onChange: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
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

/// One ai-worker dispatch: running (a file in state/ai/active) or ended lately (dispatch-log.csv).
nonisolated struct FactoryDispatch: Identifiable, Hashable, Sendable {
    let id: String
    var kind = ""
    var agent = ""
    var account = ""
    var model = ""
    /// "my-notch/filter": the repo and the worktree's folder.
    var place = ""
    /// tmux window ("@12"), for jumping to it.
    var window: String?
    /// The checkout it works in, from active/<id> or, once ended, run/<id>.wt.
    var worktree: String?
    var startedAt = Date.distantPast
    /// When dispatch-log.csv says it ended; nil while it runs.
    var endedAt: Date?
    var isLive = true
    /// The worker's RESULT word ("done", "pass", "fail") or, without one, how it ended ("closed", "failed:1").
    var outcome: String?

    /// The profile folder ai-worker gives the worker: claude "hieu" → ~/.claude-hieu, codex "default" → ~/.codex.
    func profile(home: String) -> String? {
        let base: String
        switch agent {
        case "claude": base = ".claude"
        case "codex", "deepseek": base = ".codex"
        default: return nil
        }
        return account == "default" ? "\(home)/\(base)" : "\(home)/\(base)-\(account)"
    }

    /// done for a task, pass for a review: the only answers ai-worker accepts.
    var succeeded: Bool { outcome == (kind == "review" ? "pass" : "done") }

    /// Live: what its agent's hook says (working when the hook is silent); ended: done, error or nothing to say.
    func state(session: AgentSession?) -> AgentSession.State {
        if isLive { return session?.state == .waiting ? .waiting : .working }
        if succeeded { return .done }
        return outcome == nil || outcome == "closed" || outcome == "exited" ? .idle : .error
    }

    /// The key=value lines ai-worker writes to state/ai/active/<id>.
    static func parse(id: String, active text: String, startedAt: Date) -> FactoryDispatch {
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        let slug = (fields["worktree"] ?? "").split(separator: "/").last.map(String.init) ?? ""
        let project = fields["project"] ?? ""
        return FactoryDispatch(id: id, kind: fields["kind"] ?? "", agent: fields["agent"] ?? "", account: fields["account"] ?? "",
                               model: fields["model"] ?? "", place: slug.isEmpty || slug == project ? project : "\(project)/\(slug)",
                               window: fields["window"], worktree: fields["worktree"], startedAt: startedAt)
    }

    /// The word after "RESULT:" ("**RESULT:** Done" → "done"), as ai-worker reads it.
    static func resultWord(_ text: String) -> String? {
        for line in text.split(separator: "\n") {
            let trimmed = line.drop { "*_ ".contains($0) }
            guard trimmed.lowercased().hasPrefix("result") else { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let word = trimmed[trimmed.index(after: colon)...].drop { "*_ ".contains($0) }.prefix { $0.isLetter }
            return word.isEmpty ? nil : word.lowercased()
        }
        return nil
    }

    /// Dispatches that ended after `since`, newest first, from dispatch-log.csv
    /// (ts,event,dispatch,project,kind,agent,account,model,effort,retry_of,state); the last "end" line wins.
    static func ended(log: String, since: Date) -> [FactoryDispatch] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var starts: [String: Date] = [:]
        var byID: [String: FactoryDispatch] = [:]
        for line in log.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 11, let at = format.date(from: f[0]) else { continue }
            if f[1] == "start" { starts[f[2]] = at; continue }
            guard f[1] == "end", at >= since else { continue }
            byID[f[2]] = FactoryDispatch(id: f[2], kind: f[4], agent: f[5], account: f[6], model: f[7], place: f[3],
                                         startedAt: starts[f[2]] ?? at, endedAt: at, isLive: false, outcome: f[10])
        }
        return byID.values.sorted { $0.startedAt > $1.startedAt }
    }
}

/// One row of the Agents tab: a hook session, an ai-worker dispatch, or both when the worker has a hook.
nonisolated struct AgentItem: Identifiable, Hashable, Sendable {
    enum Group: Int, Sendable { case needsYou, running, finished }

    var session: AgentSession?
    var dispatch: FactoryDispatch?
    var group: Group
    var state: AgentSession.State
    /// "E1: kiểm luồng factory" from a worker's spec heading, the request otherwise, "review · c" for a bare dispatch.
    var title: String
    /// "my-notch/factory-e2e".
    var place: String
    var agent: String
    /// When it last changed: for a dispatch without a hook, when it started or ended.
    var updated: Date
    /// Commands of this agent held for your answer.
    var approvals: [ApprovalRequest] = []

    var id: String { session?.id ?? dispatch?.id ?? title }

    /// The config dir it runs with; for a worker without a hook, the one ai-worker gave it.
    var profile: String? {
        session?.profile ?? dispatch?.profile(home: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    /// "hieu" for ~/.claude-hieu, "default" for ~/.claude or ~/.codex.
    var accountName: String? {
        guard let profile else { return dispatch?.account ?? emailName }
        let folder = (profile as NSString).lastPathComponent
        guard let dash = folder.firstIndex(of: "-") else { return "default" }
        return String(folder[folder.index(after: dash)...])
    }

    /// The AI tab's name for the session's email, for hooks older than `profile`.
    var emailName: String?

    /// The folder it works in: the worker's checkout, else the session's directory.
    var path: String? { dispatch?.worktree ?? session?.cwd }

    /// Codex asks a question through this tool while its hook still says working.
    var isAsking: Bool { session?.state == .working && session?.steps?.last?.tool == "request_user_input" }

    /// "done", "pass", "failed:1" for a dispatch; "xong" or "lỗi" for a session.
    var outcome: String? {
        if let outcome = dispatch?.outcome, dispatch?.isLive == false || session == nil { return outcome }
        switch state {
        case .done: return "xong"
        case .error: return "lỗi"
        case .idle: return "rảnh"
        default: return nil
        }
    }

    /// Sessions and dispatches as one list: what needs you, what runs, what ended; newest first in each.
    static func build(sessions: [AgentSession], dispatches: [FactoryDispatch]) -> [AgentItem] {
        var items: [AgentItem] = []
        var claimed = Set<String>()
        for session in sessions {
            let dispatch = session.dispatch.flatMap { id in dispatches.first { $0.id == id } }
            if let dispatch { claimed.insert(dispatch.id) }
            var item = AgentItem(session: session, dispatch: dispatch, group: .running, state: session.state,
                                 title: title(of: session), place: dispatch?.place ?? session.title,
                                 agent: session.agent, updated: session.updatedAt)
            if dispatch?.isLive == false, session.state != .waiting { item.state = dispatch!.state(session: nil) }
            item.group = item.state == .waiting || item.isAsking ? .needsYou : item.state == .working ? .running : .finished
            // A worker done with its turn still holds its slot until ai-worker closes it.
            if item.group == .finished, dispatch?.isLive == true { item.group = .running }
            items.append(item)
        }
        for dispatch in dispatches where !claimed.contains(dispatch.id) {
            let state = dispatch.state(session: nil)
            items.append(AgentItem(session: nil, dispatch: dispatch, group: dispatch.isLive ? .running : .finished, state: state,
                                   title: "\(dispatch.kind) · \(dispatch.place)", place: dispatch.place, agent: dispatch.agent,
                                   updated: dispatch.endedAt ?? dispatch.startedAt))
        }
        return items.sorted { ($0.group.rawValue, -$0.updated.timeIntervalSince1970) < ($1.group.rawValue, -$1.updated.timeIntervalSince1970) }
    }

    /// A worker's prompt starts "Task từ ai-worker (dispatch w…):" then its spec: the spec's "# " heading names it.
    /// The hook folds newlines into spaces, so the heading ends at the spec's next label ("Mục tiêu:").
    private static func title(of session: AgentSession) -> String {
        let prompt = session.prompt ?? ""
        if session.dispatch != nil, let start = prompt.range(of: "# ") {
            var heading = prompt[start.upperBound...].prefix { $0 != "\n" }
            if let end = heading.range(of: " Mục tiêu:") { heading = heading[..<end.lowerBound] }
            return String(heading.prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if session.dispatch == nil, !trimmed.isEmpty, trimmed.count < 4 { return "agent chính" }
        // "[Image #2] fix this" → "fix this": the attachment marker says nothing about the request.
        let first = prompt.split(separator: "\n").first.map {
            $0.replacingOccurrences(of: #"^(\[Image #\d+\]\s*)+"#, with: "", options: .regularExpression)
        }
        return first.flatMap { $0.isEmpty ? nil : $0 } ?? session.detail ?? "Phiên mới"
    }
}

/// "6 files changed, 454 insertions(+), 6 deletions(-)".
nonisolated struct DiffStat: Hashable, Sendable {
    var files = 0, added = 0, removed = 0

    init(files: Int = 0, added: Int = 0, removed: Int = 0) { (self.files, self.added, self.removed) = (files, added, removed) }

    /// Parses `git diff --shortstat`; nil when the checkout is clean.
    init?(shortstat: String) {
        func number(before word: String) -> Int {
            guard let range = shortstat.range(of: word) else { return 0 }
            return Int(shortstat[..<range.lowerBound].split(separator: " ").last ?? "") ?? 0
        }
        files = number(before: " file"); added = number(before: " insertion"); removed = number(before: " deletion")
        if files == 0 { return nil }
    }
}

nonisolated struct RepoStatus: Hashable, Sendable {
    var branch: String?
    var diff: DiffStat?
}

/// How many rows of PLAN.md's last "## Bảng task" table are done (TRẠNG THÁI starts with done or pass).
nonisolated struct PlanProgress: Hashable, Sendable {
    var done: Int
    var total: Int
    /// Rows never dispatched: DISPATCH is empty or "-".
    var pending = 0

    init(done: Int, total: Int, pending: Int = 0) { (self.done, self.total, self.pending) = (done, total, pending) }

    init?(markdown: String) {
        guard let start = markdown.range(of: "## Bảng task", options: .backwards) else { return nil }
        let rows = markdown[start.upperBound...].split(separator: "\n")
            .drop { !$0.hasPrefix("|") }
            .prefix { $0.hasPrefix("|") }
            .dropFirst(2) // header and |---|
        let cells = rows.map { row in
            row.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        let states = cells.map { $0.last ?? "" }
        guard !states.isEmpty else { return nil }
        // DISPATCH is the column before TRẠNG THÁI.
        pending = cells.filter { $0.count >= 2 && ["", "-", "–"].contains($0[$0.count - 2]) && !$0.last!.hasPrefix("bỏ") }.count
        total = states.count
        done = states.filter { $0.hasPrefix("done") || $0.hasPrefix("pass") }.count
    }
}

/// The last line of <repo>/.git/ai/gate.log: "<epoch> <scope> PASS|FAIL <checkout>".
nonisolated struct GateRun: Hashable, Sendable {
    var at: Date
    var scope: String
    var passed: Bool

    init(at: Date, scope: String, passed: Bool) { (self.at, self.scope, self.passed) = (at, scope, passed) }

    init?(log: String) {
        guard let line = log.split(separator: "\n").last else { return nil }
        let f = line.split(separator: " ")
        guard f.count >= 3, let epoch = TimeInterval(f[0]) else { return nil }
        (at, scope, passed) = (Date(timeIntervalSince1970: epoch), String(f[1]), f[2] == "PASS")
    }
}

nonisolated struct ProjectFiles: Hashable, Sendable {
    var plan: PlanProgress?
    var gate: GateRun?
}

/// One repo in the Agents tab: its agents, the accounts they use, and what git and the factory files say.
nonisolated struct ProjectSummary: Identifiable, Hashable, Sendable {
    /// Main checkout path; a bare name when the agents' folders are gone (a finished worker in /tmp).
    let id: String
    var name: String
    var items: [AgentItem]
    var git: RepoStatus?
    var files: ProjectFiles?

    var approvals: [ApprovalRequest] { items.flatMap(\.approvals).sorted { $0.at < $1.at } }

    /// "ngph": the account of the agent that asks `request`.
    func accountName(of request: ApprovalRequest) -> String? {
        items.first { $0.approvals.contains { $0.id == request.id } }?.accountName
    }
    var needsYou: [AgentItem] { items.filter { $0.group == .needsYou } }
    var running: [AgentItem] { items.filter { $0.group == .running } }
    var finished: [AgentItem] { items.filter { $0.group == .finished } }
    var updated: Date { items.map(\.updated).max() ?? .distantPast }
    /// The colour of its dot: needs you, else running, else the newest ending.
    var state: AgentSession.State {
        if !needsYou.isEmpty { return .waiting }
        if !running.isEmpty { return .working }
        return finished.first?.state ?? .idle
    }
    /// The agent started by hand (no dispatch), busiest first: the one that hands work to the workers.
    var coordinator: AgentItem? { items.first { $0.dispatch == nil && $0.group != .finished } ?? items.first { $0.dispatch == nil } }
    var workers: [AgentItem] { items.filter { $0.dispatch != nil } }

    static func build(items: [AgentItem], root: (String) -> String?, git: [String: RepoStatus],
                      files: [String: ProjectFiles]) -> [ProjectSummary] {
        let names = Dictionary(git.keys.map { (($0 as NSString).lastPathComponent, $0) }) { first, _ in first }
        var byID: [String: ProjectSummary] = [:]
        var order: [String] = []
        for item in items {
            let key = item.path.flatMap(root) ?? names[item.dispatch?.place.split(separator: "/").first.map(String.init) ?? ""]
                ?? item.dispatch?.place.split(separator: "/").first.map(String.init) ?? item.place
            if byID[key] == nil {
                order.append(key)
                byID[key] = ProjectSummary(id: key, name: (key as NSString).lastPathComponent, items: [], git: git[key], files: files[key])
            }
            byID[key]!.items.append(item)
        }
        let rank: [AgentSession.State: Int] = [.waiting: 0, .working: 1, .error: 2, .done: 3, .idle: 4]
        return order.compactMap { byID[$0] }.sorted {
            ($0.approvals.isEmpty ? 1 : 0, rank[$0.state]!, -$0.updated.timeIntervalSince1970)
                < ($1.approvals.isEmpty ? 1 : 0, rank[$1.state]!, -$1.updated.timeIntervalSince1970)
        }
    }
}

extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
