import Foundation
import Testing
@testable import MyNotch

@Suite struct AgentsTests {
    private func session(_ id: String, _ state: AgentSession.State, cwd: String = "/w/app", updated: TimeInterval = 0,
                         account: String? = nil, dispatch: String? = nil) -> AgentSession {
        AgentSession(agent: "claude", session: id, cwd: cwd, state: state, pid: 1, orca: false, updated: updated, account: account,
                     dispatch: dispatch)
    }

    @Test func decodesWhatTheHookWrites() throws {
        let json = #"{"state":"waiting","detail":"Chờ duyệt: Bash · make test","prompt":"fix it","agent":"claude","session":"abc","cwd":"/w/app","pid":42,"orca":true,"updated":1731750000.5}"#
        let decoded = try JSONDecoder().decode(AgentSession.self, from: Data(json.utf8))
        #expect(decoded.state == .waiting)
        #expect(decoded.id == "claude-abc")
        #expect(decoded.orca == true)
        #expect(decoded.account == nil)
        let withAccount = try JSONDecoder().decode(AgentSession.self, from: Data(json.replacingOccurrences(of: "}", with: #","account":"tp@x.com"}"#).utf8))
        #expect(withAccount.account == "tp@x.com")
    }

    @Test func accountNameFromTheAITabElseBeforeTheAt() {
        let names = ["tp@x.com": "tp"]
        #expect(AgentSession.accountName("tp@x.com", names: names) == "tp")
        #expect(AgentSession.accountName("hoang.le@y.com", names: names) == "hoang.le")
    }

    @Test func repoCountsStatesAndAccounts() {
        let repo = RepoNode.build(sessions: [
            session("a", .working, account: "tp@x.com"), session("b", .working, account: "hoang@y.com"),
            session("c", .waiting, account: "tp@x.com"), session("d", .done),
        ], worktrees: [])[0]
        #expect(repo.counts == [.working: 2, .waiting: 1, .done: 1])
        #expect(repo.accounts == ["hoang@y.com", "tp@x.com"])
    }

    @Test func orcaWorktreeShowsRepoAndWorktree() {
        #expect(session("a", .idle, cwd: "/Users/me/orca/workspaces/my-madison/ai-smoke3").title == "my-madison/ai-smoke3")
        #expect(session("a", .idle, cwd: "/Users/me/workspace/my-notch").title == "my-notch")
        let orca = session("a", .idle, cwd: "/Users/me/orca/workspaces/my-notch/agents-wing")
        #expect(orca.project == "my-notch" && orca.worktree == "agents-wing")
        #expect(session("a", .idle, cwd: "/Users/me/workspace/my-notch").worktree == nil)
    }

    @Test func aiWorkerWorktreeShowsRepoAndWorktree() {
        let cwd = "/Users/me/workspace/personal/my-notch.wt/agents-wt"
        #expect(session("a", .idle, cwd: cwd, dispatch: "w1").title == "my-notch/agents-wt")
        #expect(session("a", .idle, cwd: cwd + "/MyNotch", dispatch: "w1").title == "my-notch/agents-wt")
        let plain = session("a", .idle, cwd: "/w/archive.wt/my-notch")
        #expect(plain.title == "my-notch" && plain.worktree == nil)
    }

    @Test func decodesWithoutOrcaButWithWorkerFields() throws {
        let json = #"{"state":"working","agent":"codex","session":"abc","cwd":"/w/app","pid":42,"updated":1,"kind":"impl","dispatch":"w1"}"#
        let decoded = try JSONDecoder().decode(AgentSession.self, from: Data(json.utf8))
        #expect(decoded.orca == nil)
        #expect(decoded.kind == "impl" && decoded.dispatch == "w1")
    }

    @Test func waitingFirstThenNewest() {
        let ordered = AgentSession.ordered([
            session("done", .done, updated: 9), session("old", .working, updated: 1),
            session("new", .working, updated: 5), session("ask", .waiting, updated: 0),
        ])
        #expect(ordered.map(\.session) == ["ask", "new", "old", "done"])
    }

    private static let porcelain = """
        worktree /w/my-notch
        HEAD aa11
        branch refs/heads/master

        worktree /orca/my-notch/agents-wing
        HEAD aa11
        branch refs/heads/npmh310/agents-wing

        worktree /orca/my-notch/detached
        HEAD bb22
        detached

        """

    @Test func parsesWorktreeList() {
        let list = GitWorktree.parse(porcelain: Self.porcelain)
        #expect(list.map(\.path) == ["/w/my-notch", "/orca/my-notch/agents-wing", "/orca/my-notch/detached"])
        #expect(list.map(\.branch) == ["master", "npmh310/agents-wing", nil])
        #expect(list.map(\.isMain) == [true, false, false])
    }

    @Test func treePutsAgentsInTheirCheckout() {
        let worktrees = GitWorktree.parse(porcelain: Self.porcelain)
        let tree = RepoNode.build(sessions: [
            session("sub", .working, cwd: "/orca/my-notch/agents-wing/MyNotch"),
            session("wait", .waiting, cwd: "/orca/my-notch/agents-wing"),
            session("home", .done, cwd: "/Users/me"),
        ], worktrees: [worktrees, worktrees])
        #expect(tree.map(\.name) == ["me", "my-notch"])
        let repo = tree[1]
        #expect(repo.worktrees.map(\.name) == ["my-notch", "agents-wing", "detached"])
        #expect(repo.worktrees[1].sessions.map(\.session) == ["wait", "sub"])
        #expect(repo.worktrees[1].state == .waiting)
        #expect(repo.main.sessions.isEmpty && repo.main.state == nil)
        #expect(tree[0].main.branch == nil)
    }

    @Test func arrivalsOnlyOnChangeToWaitingOrDone() {
        let previous: [String: AgentSession.State] = ["claude-a": .working, "claude-b": .waiting, "claude-c": .working]
        let now = [session("a", .waiting), session("b", .waiting), session("c", .error), session("d", .done)]
        // a just started waiting, d is new and done; b was already waiting, c is not waiting/done.
        #expect(AgentSession.arrivals(from: previous, to: now).map(\.session) == ["a", "d"])
    }

    @Test func parsesAnActiveDispatch() {
        let text = "slot=codex:ngph\nproject=my-notch\nkind=impl\nagent=codex\naccount=ngph\nmodel=gpt-6.1\neffort=medium\nretry_of=\nkey=/x\nworktree=/w/my-notch.wt/export\nwindow=@7\n"
        let d = FactoryDispatch.parse(id: "w1", active: text, startedAt: .distantPast)
        #expect(d.kind == "impl" && d.agent == "codex" && d.account == "ngph" && d.model == "gpt-6.1")
        #expect(d.place == "my-notch/export")
        #expect(d.window == "@7")
        #expect(d.isLive)
        // A worker run in the repo itself shows only the repo.
        #expect(FactoryDispatch.parse(id: "w2", active: "project=app\nworktree=/w/app\n", startedAt: .now).place == "app")
    }

    @Test func readsTheResultWordLikeAIWorker() {
        #expect(FactoryDispatch.resultWord("**RESULT:** Done\nFILES: a") == "done")
        #expect(FactoryDispatch.resultWord("note\nRESULT: pass|fail") == "pass")
        #expect(FactoryDispatch.resultWord("FILES: a.py") == nil)
    }

    @Test func dispatchStateFollowsKindAndHook() {
        var d = FactoryDispatch(id: "w1", kind: "review")
        #expect(d.state(session: nil) == .working)
        #expect(d.state(session: session("s", .waiting, dispatch: "w1")) == .waiting)
        d.isLive = false
        d.outcome = "pass"; #expect(d.state(session: nil) == .done)
        d.outcome = "done"; #expect(d.state(session: nil) == .error) // a review must say pass
        d.kind = "impl"; #expect(d.state(session: nil) == .done)
        d.outcome = "closed"; #expect(d.state(session: nil) == .idle)
        d.outcome = "invalid"; #expect(d.state(session: nil) == .error)
    }

    @Test func endedDispatchesFromTheLog() throws {
        let log = """
        ts,event,dispatch,project,kind,agent,account,model,effort,retry_of,state
        2026-12-05T10:00:00,start,w1,app,impl,claude,ha,sonnet,medium,,-
        2026-12-05T10:05:00,end,w1,app,impl,claude,ha,sonnet,medium,,done
        2026-12-05T10:06:00,end,w1,app,impl,claude,ha,sonnet,medium,,closed
        2026-12-05T08:00:00,end,w0,app,impl,claude,ha,sonnet,medium,,done
        """
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let ended = FactoryDispatch.ended(log: log, since: try #require(format.date(from: "2026-12-05T09:00:00")))
        #expect(ended.map(\.id) == ["w1"])
        #expect(ended[0].outcome == "closed")
        #expect(ended[0].startedAt == format.date(from: "2026-12-05T10:00:00"))
        #expect(!ended[0].isLive)
    }

    @Test func inboxGroupsAndMergesWorkers() {
        var worker = session("w", .waiting, cwd: "/w/app.wt/e2e", updated: 50, dispatch: "w1")
        worker.prompt = "Task từ ai-worker (dispatch w1):\n\n# E1: kiểm luồng\nChỉ sửa: a.md"
        var asking = session("q", .working, updated: 40)
        asking.steps = [.init(tool: "request_user_input", target: nil, at: 0)]
        var mine = session("m", .working, updated: 30)
        mine.prompt = "làm lại tab\nchi tiết"
        let done = session("d", .done, updated: 20)
        let live = FactoryDispatch(id: "w1", kind: "mech", agent: "codex", account: "default", place: "app/e2e")
        let bare = FactoryDispatch(id: "w2", kind: "review", agent: "codex", account: "ngph", place: "c",
                                   startedAt: Date(timeIntervalSince1970: 5), endedAt: Date(timeIntervalSince1970: 10), isLive: false, outcome: "pass")
        let items = AgentItem.build(sessions: [done, mine, asking, worker], dispatches: [live, bare])
        #expect(items.map(\.id) == ["claude-w", "claude-q", "claude-m", "claude-d", "w2"])
        #expect(items.map(\.group) == [.needsYou, .needsYou, .running, .finished, .finished])
        #expect(items[0].title == "E1: kiểm luồng")
        var folded = worker
        folded.prompt = "Task từ ai-worker (dispatch w1): # E1: kiểm luồng Mục tiêu: tạo file"
        #expect(AgentItem.build(sessions: [folded], dispatches: [])[0].title == "E1: kiểm luồng")
        #expect(items[0].place == "app/e2e")
        #expect(items[0].dispatch?.id == "w1")
        #expect(items[1].isAsking)
        #expect(items[2].title == "làm lại tab")
        mine.prompt = "[Image #2] [Image #3] toàn bộ UI này khó dùng"
        #expect(AgentItem.build(sessions: [mine], dispatches: [])[0].title == "toàn bộ UI này khó dùng")
        #expect(items[3].outcome == "xong")
        #expect(items[4].title == "review · c" && items[4].outcome == "pass" && items[4].state == .done)
    }

    @Test func endedWorkerTakesItsDispatchOutcome() {
        let worker = session("w", .done, dispatch: "w1")
        let ended = FactoryDispatch(id: "w1", kind: "impl", isLive: false, outcome: "invalid")
        let item = AgentItem.build(sessions: [worker], dispatches: [ended])[0]
        #expect(item.group == .finished)
        #expect(item.state == .error)
        #expect(item.outcome == "invalid")
    }
}

@Suite struct AgentProjectsTests {
    @Test func parsesShortstat() {
        let diff = DiffStat(shortstat: " 6 files changed, 454 insertions(+), 6 deletions(-)\n")
        #expect(diff == DiffStat(files: 6, added: 454, removed: 6))
        #expect(DiffStat(shortstat: " 1 file changed, 2 deletions(-)") == DiffStat(files: 1, added: 0, removed: 2))
        #expect(DiffStat(shortstat: "") == nil)
    }

    @Test func countsTheLastTaskTable() {
        let plan = """
        ## Bảng task
        | TASK | VIỆC | TRẠNG THÁI |
        |---|---|---|
        | X | cũ | done |

        ## Bảng task
        | TASK | VIỆC | TRẠNG THÁI |
        |---|---|---|
        | P1 | hook | done (gate pass) |
        | P2 | gate | pass |
        | P3 | ui | fail: lệch |
        | P4 | x | - |
        ghi chú
        """
        #expect(PlanProgress(markdown: plan) == PlanProgress(done: 2, total: 4))
        #expect(PlanProgress(markdown: "# không có bảng") == nil)
        let dispatched = """
        ## Bảng task
        | TASK | DISPATCH | TRẠNG THÁI |
        |---|---|---|
        | E1 | w1 | done |
        | E2 | - | bỏ (thừa) |
        | R1 | w2 | fail |
        | F1 | - | - |
        """
        #expect(PlanProgress(markdown: dispatched) == PlanProgress(done: 1, total: 4, pending: 1))
    }

    @Test func readsTheLastGateRun() {
        let gate = GateRun(log: "1 all FAIL a\n1796517189 hook PASS my-notch\n")
        #expect(gate == GateRun(at: Date(timeIntervalSince1970: 1_796_517_189), scope: "hook", passed: true))
        #expect(GateRun(log: "") == nil)
    }

    @Test func groupsAgentsByRepoNeedingYouFirst() {
        func session(_ id: String, _ state: AgentSession.State, _ cwd: String, profile: String? = nil, dispatch: String? = nil) -> AgentSession {
            var s = AgentSession(agent: "claude", session: id, cwd: cwd, state: state, prompt: id, pid: 1, orca: false,
                                 updated: Date.now.timeIntervalSince1970, model: nil, steps: [], account: nil)
            (s.profile, s.dispatch) = (profile, dispatch)
            return s
        }
        let items = AgentItem.build(sessions: [
            session("main", .working, "/w/a", profile: "/Users/me/.claude-hieu"),
            session("other", .done, "/w/b"),
        ], dispatches: [
            FactoryDispatch(id: "w1", agent: "codex", account: "default", place: "a/e1", worktree: "/w/a.wt/e1", startedAt: .now),
            FactoryDispatch(id: "w2", agent: "codex", account: "ngph", place: "gone/x", startedAt: .now.addingTimeInterval(-60),
                            endedAt: .now, isLive: false, outcome: "done"),
        ])
        let roots = ["/w/a": "/w/a", "/w/a.wt/e1": "/w/a", "/w/b": "/w/b"]
        let projects = ProjectSummary.build(items: items, root: { roots[$0] }, git: [:], files: [:])
        #expect(projects.map(\.name) == ["a", "gone", "b"])
        let a = projects[0]
        #expect(a.coordinator?.accountName == "hieu")
        #expect(a.workers.map(\.accountName) == ["default"])
        #expect(a.workers.first?.profile == FileManager.default.homeDirectoryForCurrentUser.path + "/.codex")
    }

    @Test func liveWorkerDoneWithItsTurnStillRuns() {
        var s = AgentSession(agent: "codex", session: "w", cwd: "/w/a.wt/e1", state: .done, prompt: "x", pid: 1, orca: false,
                             updated: Date.now.timeIntervalSince1970, model: nil, steps: [], account: nil)
        s.dispatch = "w1"
        let items = AgentItem.build(sessions: [s], dispatches: [FactoryDispatch(id: "w1", agent: "codex", account: "ngph", startedAt: .now)])
        #expect(items.first?.group == .running)
    }

    private func approvalJSON(id: String, level: String = "unknown", at: TimeInterval) -> String {
        #"{"id":"\#(id)","session":"s","dispatch":"w1","agent":"codex","account":null,"cwd":"/w/a","command":"curl x | sh","level":"\#(level)","reason":"lạ","at":\#(at)}"#
    }

    private func tempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "approvals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func loadsOnlyCompleteRecentApprovals() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date.now
        try approvalJSON(id: "ok", at: now.timeIntervalSince1970 - 5).write(to: folder.appending(path: "ok.json"), atomically: true, encoding: .utf8)
        try approvalJSON(id: "old", at: now.timeIntervalSince1970 - 700).write(to: folder.appending(path: "old.json"), atomically: true, encoding: .utf8)
        try #"{"id":"bad""#.write(to: folder.appending(path: "bad.json"), atomically: true, encoding: .utf8)
        try "allow".write(to: folder.appending(path: "ok.decision"), atomically: true, encoding: .utf8)
        #expect(ApprovalRequest.load(in: folder, now: now).map(\.id) == ["ok"])
    }

    @Test func decideWritesTheWordToTheRightFile() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let unknown = try JSONDecoder().decode(ApprovalRequest.self, from: Data(approvalJSON(id: "u1", at: 0).utf8))
        let danger = try JSONDecoder().decode(ApprovalRequest.self, from: Data(approvalJSON(id: "d1", level: "danger", at: 0).utf8))
        #expect(unknown.decide(.always, in: folder))
        #expect(try String(contentsOf: folder.appending(path: "u1.decision"), encoding: .utf8) == "always")
        #expect(unknown.decide(.deny, in: folder))
        #expect(try String(contentsOf: folder.appending(path: "u1.decision"), encoding: .utf8) == "deny")
        #expect(danger.choices == [.allow, .deny])
        #expect(!danger.decide(.always, in: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["u1.decision"])
    }

    @Test func projectWithAnApprovalComesFirst() throws {
        let request = try JSONDecoder().decode(ApprovalRequest.self, from: Data(approvalJSON(id: "u1", at: 0).utf8))
        let main = AgentSession(agent: "claude", session: "m", cwd: "/w/a", state: .working, prompt: "main", pid: 1, orca: false, updated: 0, account: nil)
        var worker = main
        (worker.session, worker.cwd, worker.dispatch) = ("w", "/w/b", "w1")
        var items = AgentItem.build(sessions: [main, worker], dispatches: [])
        for i in items.indices where items[i].session?.dispatch == "w1" { items[i].approvals = [request] }
        let projects = ProjectSummary.build(items: items, root: { $0 }, git: [:], files: [:])
        #expect(projects.first?.name == "b")
        #expect(projects.first?.approvals == [request])
    }

    @Test func shortMainPromptIsCalledMainAgent() {
        let s = AgentSession(agent: "claude", session: "m", cwd: "/w/a", state: .working, prompt: "ok", pid: 1, orca: false, updated: 0, account: nil)
        #expect(AgentItem.build(sessions: [s], dispatches: []).first?.title == "agent chính")
    }

    // MARK: Factory window

    private static let board = """
    # Plan

    ## Bảng task
    | TASK | VIỆC | ACCOUNT | MODEL | DISPATCH | TRẠNG THÁI |
    |---|---|---|---|---|---|
    | X | cũ | a | m | w0 | done |

    ## Bảng task
    | TASK | VIỆC | ACCOUNT | MODEL | DISPATCH | TRẠNG THÁI |
    |---|---|---|---|---|---|
    | T1 | luật 3 mức | ngph | | `w1` | chờ |
    | T2 | thẻ duyệt | ha | sonnet-5-5 | w2 | done (gate pass) |
    | T3 | cửa sổ | ha | sonnet-5-5 | - | chờ T2 |
    | R | review | default | | w3, w4 | fail: lệch |
    | Z | bỏ | | | | bỏ (thừa) |

    ghi chú
    """

    @Test func parsesEveryRowOfTheLastTaskTable() {
        let tasks = PlanTask.parse(markdown: Self.board)
        #expect(tasks.map(\.id) == ["T1", "T2", "T3", "R", "Z"])
        #expect(tasks[0] == PlanTask(id: "T1", title: "luật 3 mức", account: "ngph", model: "", dispatch: "w1", status: "chờ"))
        #expect(tasks[1].model == "sonnet-5-5")
        #expect(tasks.map(\.dispatchID) == ["w1", "w2", nil, "w4", nil])
        #expect(PlanTask.parse(markdown: "# không có bảng").isEmpty)
        // A table without ACCOUNT/MODEL/DISPATCH still gives task, title and the last column.
        let small = PlanTask.parse(markdown: "## Bảng task\n| TASK | VIỆC | TRẠNG THÁI |\n|---|---|---|\n| A | làm | done |\n")
        #expect(small == [PlanTask(id: "A", title: "làm", account: "", model: "", dispatch: "", status: "done")])
        #expect(PlanTask.picked(tasks, id: "T3")?.id == "T3")
        #expect(PlanTask.picked(tasks, id: nil)?.id == "R")
    }

    @Test func tasksTakeTheirStateFromTheDispatch() {
        func dispatch(_ id: String, live: Bool, outcome: String? = nil, kind: String = "impl") -> FactoryDispatch {
            FactoryDispatch(id: id, kind: kind, isLive: live, outcome: outcome)
        }
        let dispatches = [dispatch("w1", live: true), dispatch("w2", live: false, outcome: "done"),
                          dispatch("w4", live: false, outcome: "failed:1", kind: "review"), dispatch("w9", live: false, outcome: "closed")]
        let shown = PlanTask.parse(markdown: Self.board).map { $0.shown(dispatches: dispatches) }
        #expect(shown[0].text == "đang chạy" && shown[0].tone == .running)
        #expect(shown[1].text == "done" && shown[1].tone == .ok)
        #expect(shown[2].text == "chờ T2" && shown[2].tone == .idle) // no dispatch: the plan's own words
        #expect(shown[3].text == "failed:1" && shown[3].tone == .fail)
        #expect(shown[4].text == "bỏ (thừa)")
        // A closed or unknown dispatch: the plan's words, coloured by their start.
        let closed = PlanTask(id: "C", title: "", account: "", model: "", dispatch: "w9", status: "fail: lệch")
        #expect(closed.shown(dispatches: dispatches).tone == .fail)
        #expect(PlanTask(id: "D", title: "", account: "", model: "", dispatch: "w77", status: "pass").shown(dispatches: dispatches).tone == .ok)
    }

    @Test func retryCommandReusesTheSpecAndWorktree() {
        let dispatch = FactoryDispatch(id: "w12", kind: "impl", agent: "codex", worktree: "/w/my-notch.wt/factory-e2e")
        #expect(dispatch.retryCommand == "ai-worker codex auto --kind impl --spec ~/.local/state/ai/run/w12.prompt.md --retry-of w12 --worktree path:/w/my-notch.wt/factory-e2e")
        var spaced = dispatch
        spaced.worktree = "/w/my app.wt/it's"
        #expect(spaced.retryCommand.hasSuffix(#"--worktree 'path:/w/my app.wt/it'\''s'"#))
        spaced.worktree = nil
        #expect(!spaced.retryCommand.contains("--worktree"))
    }

    @Test func readsOnlyTheTailOfTheDispatchLog() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "factory-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = "2026-12-05T10:05:00,end,w-old,app,impl,claude,ha,sonnet,medium,,done\n"
        let recent = "2026-12-05T11:05:00,end,w-new,app,impl,claude,ha,sonnet,medium,,done\n"
        let log = folder.appending(path: "dispatch-log.csv")
        try (old + String(repeating: "x", count: 70_000) + "\n" + recent).write(to: log, atomically: true, encoding: .utf8)
        #expect(FactoryDispatch.tail(of: log).utf8.count <= 64 * 1024)
        #expect(FactoryDispatch.ended(logFile: log, since: .distantPast).map(\.id) == ["w-new"]) // w-old lies before the last 64 KB
        #expect(FactoryDispatch.ended(logFile: folder.appending(path: "none.csv"), since: .distantPast).isEmpty)
        let short = folder.appending(path: "short.csv")
        try (old + recent).write(to: short, atomically: true, encoding: .utf8)
        #expect(Set(FactoryDispatch.ended(logFile: short, since: .distantPast).map(\.id)) == ["w-old", "w-new"])
    }

    @Test func readsTheTaggedLinesOfAResult() {
        let result = FactoryResult(markdown: """
        **RESULT:** Fail
        FILES: a.swift
        - ISSUES: `ai-worker:97` đổi tên
        ISSUES: hai
        ISSUES: ba
        NOTE: gate bị chặn
        lung tung
        """)
        #expect(result.word == "fail")
        #expect(result.lines.map(\.tag) == ["FILES", "ISSUES", "ISSUES", "ISSUES", "NOTE"])
        #expect(result.lines[1].text == "`ai-worker:97` đổi tên")
        #expect(FactoryResult(markdown: "chỉ chữ thường\nhai").lines.map(\.text) == ["chỉ chữ thường", "hai"])
        let state = FileManager.default.temporaryDirectory.appending(path: "no-results-\(UUID().uuidString)")
        #expect(FactoryResult.load(dispatch: "w1", state: state) == nil)
    }

    @Test func cleanupListsWhatNobodyWorksIn() {
        let live = FactoryDispatch(id: "w1", worktree: "/w/app.wt/busy")
        var gone = FactoryDispatch(id: "w2", worktree: "/w/app.wt/gone")
        gone.isLive = false
        #expect(FactoryCleanup.strays(folders: ["/w/app.wt/gone", "/w/app.wt/busy", "/w/app.wt/old"], live: [live, gone])
            == ["/w/app.wt/gone", "/w/app.wt/old"])
        let closed = FactoryDispatch(id: "w3", worktree: "/w/app.wt/gone", isLive: false, outcome: "closed")
        gone.outcome = "done"
        #expect(FactoryCleanup.unclosed([live, gone, closed]).map(\.id) == ["w2"])
        let stray = FactoryCleanup.Stray(path: "/w/app.wt/old tree", changes: 0)
        #expect(stray.removeCommand(repo: "/w/app") == "git -C /w/app worktree remove '/w/app.wt/old tree'")
        #expect(stray.name == "old tree")
    }

    @Test func approvalCardNamesTheAskingAccount() throws {
        let request = try JSONDecoder().decode(ApprovalRequest.self, from: Data(approvalJSON(id: "u1", at: 0).utf8))
        var worker = AgentSession(agent: "codex", session: "w", cwd: "/w/b", state: .waiting, pid: 1, orca: false, updated: 0, account: nil, dispatch: "w1")
        worker.profile = "/Users/me/.codex-ngph"
        var items = AgentItem.build(sessions: [worker], dispatches: [])
        items[0].approvals = [request]
        let project = ProjectSummary.build(items: items, root: { $0 }, git: [:], files: [:])[0]
        #expect(project.accountName(of: request) == "ngph")
    }
}
