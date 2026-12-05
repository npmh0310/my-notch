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
}
