import Foundation
import Testing
@testable import MyNotch

@Suite struct AgentsTests {
    private func session(_ id: String, _ state: AgentSession.State, cwd: String = "/w/app", updated: TimeInterval = 0) -> AgentSession {
        AgentSession(agent: "claude", session: id, cwd: cwd, state: state, pid: 1, orca: false, updated: updated)
    }

    @Test func decodesWhatTheHookWrites() throws {
        let json = #"{"state":"waiting","detail":"Chờ duyệt: Bash · make test","prompt":"fix it","agent":"claude","session":"abc","cwd":"/w/app","pid":42,"orca":true,"updated":1731750000.5}"#
        let decoded = try JSONDecoder().decode(AgentSession.self, from: Data(json.utf8))
        #expect(decoded.state == .waiting)
        #expect(decoded.id == "claude-abc")
        #expect(decoded.orca)
    }

    @Test func orcaWorktreeShowsRepoAndWorktree() {
        #expect(session("a", .idle, cwd: "/Users/me/orca/workspaces/my-madison/ai-smoke3").title == "my-madison/ai-smoke3")
        #expect(session("a", .idle, cwd: "/Users/me/workspace/my-notch").title == "my-notch")
    }

    @Test func waitingFirstThenNewest() {
        let ordered = AgentSession.ordered([
            session("done", .done, updated: 9), session("old", .working, updated: 1),
            session("new", .working, updated: 5), session("ask", .waiting, updated: 0),
        ])
        #expect(ordered.map(\.session) == ["ask", "new", "old", "done"])
    }
}
