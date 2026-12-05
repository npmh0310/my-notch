import Foundation
import Testing
@testable import MyNotch

@Suite struct ProjectsTests {
    @Test func droppedFileIsCopiedWithoutOverwriting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let destination = root.appendingPathComponent("project", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("ảnh test.txt")
        let original = Data("original".utf8)
        try original.write(to: source)
        try ProjectsStore.copyFile(source, into: destination.path)
        let copied = destination.appendingPathComponent(source.lastPathComponent)
        #expect(try Data(contentsOf: copied) == original)
        #expect(try Data(contentsOf: source) == original)

        try Data("changed".utf8).write(to: source)
        #expect(throws: (any Error).self) { try ProjectsStore.copyFile(source, into: destination.path) }
        #expect(try Data(contentsOf: copied) == original)
        #expect(throws: (any Error).self) { try ProjectsStore.copyFile(destination, into: destination.path) }
        #expect(throws: (any Error).self) {
            try ProjectsStore.copyFile(URL(string: "https://example.com/file.txt")!, into: destination.path)
        }
    }

    private func project(_ name: String, group: String = "personal", parent: String? = nil, minutesAgo: Double? = nil) -> Project {
        Project(id: "/w/\(group)/\(parent.map { "\($0)/" } ?? "")\(name)", name: name, group: group, parent: parent,
                lastActivity: minutesAgo.map { Date.now - $0 * 60 })
    }

    @Test func pinnedFirstThenMostRecent() {
        let a = project("a", minutesAgo: 5), b = project("b", minutesAgo: 1), c = project("c"), d = project("d", minutesAgo: 600)
        let sorted = ProjectRanking.sorted([a, b, c, d], pinned: [d.id])
        #expect(sorted.map(\.name) == ["d", "b", "a", "c"])
    }

    @Test func searchPrefersPrefixThenSubstringThenLettersInOrder() {
        let projects = [project("madison-portal", group: "madison"), project("portal-x"), project("gl-docs", group: "madison"),
                        project("ai-daily-fe")]
        #expect(ProjectRanking.search(projects, query: "port").map(\.name) == ["portal-x", "madison-portal"])
        // Initials beat a substring elsewhere ("exa-mp-le").
        let withExample = projects + [project("rag-example")]
        #expect(ProjectRanking.search(withExample, query: "mp").first?.name == "madison-portal")
        // The group matches too: every madison project.
        #expect(Set(ProjectRanking.search(projects, query: "madison").map(\.name)) == ["madison-portal", "gl-docs"])
        #expect(ProjectRanking.search(projects, query: "zzz").isEmpty)
    }

    @Test func nestedRepoMatchesByParent() {
        let boidat = project("boidat", group: "start-up", parent: "tium-power")
        #expect(ProjectRanking.search([boidat, project("devdock")], query: "tium").map(\.name) == ["boidat"])
    }

    @Test func encodesPathsLikeClaudeCode() {
        #expect(ProjectScanner.encode("/Users/me/workspace/start-up/g.news") == "-Users-me-workspace-start-up-g-news")
    }

    @Test func scansGroupsProjectsAndNestedRepos() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("projects-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fm = FileManager.default
        for dir in ["madison/portal/.git", "start-up/tium-power/boidat/.git", "start-up/tium-power/node_modules/x/.git",
                    "start-up/tium-power/docs", ".hidden/x"] {
            try fm.createDirectory(atPath: "\(root)/\(dir)", withIntermediateDirectories: true)
        }
        try Data().write(to: URL(fileURLWithPath: "\(root)/madison/README.md"))

        let projects = ProjectScanner.folders(root: root)
        #expect(projects.map(\.name) == ["portal", "tium-power", "boidat"])
        #expect(projects.last?.parent == "tium-power")
        #expect(projects.last?.group == "start-up")
    }

    @Test func startCommandFromPackageJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        #expect(ProjectsStore.startCommand(at: dir) == nil)
        try Data(#"{"scripts":{"test":"x"}}"#.utf8).write(to: URL(fileURLWithPath: "\(dir)/package.json"))
        #expect(ProjectsStore.startCommand(at: dir) == nil)
        try Data(#"{"scripts":{"start":"bun bot.ts"}}"#.utf8).write(to: URL(fileURLWithPath: "\(dir)/package.json"))
        #expect(ProjectsStore.startCommand(at: dir) == "npm start")
        try Data().write(to: URL(fileURLWithPath: "\(dir)/bun.lock"))
        #expect(ProjectsStore.startCommand(at: dir) == "bun start")
        #expect(TerminalLauncher.script(for: dir, running: "bun start").contains("&& clear && bun start"))
        try Data(#"{"scripts":{"start":"x","dev":"y"}}"#.utf8).write(to: URL(fileURLWithPath: "\(dir)/package.json"))
        #expect(ProjectsStore.startCommand(at: dir, scripts: ["dev", "start"]) == "bun run dev")
    }

    @Test func recentPortsRemembered() {
        var port = ListeningPort(port: 3000, pid: 1, processName: "node", uid: 0, addresses: ["*"])
        port.category = .project
        port.project = ProjectInfo(name: "app", root: "/nonexistent/app")
        port.command = "node server.js"
        let t0 = Date(timeIntervalSince1970: 0)
        let first = PortsStore.remember([port], in: [], now: t0)
        #expect(first.map(\.command) == ["node server.js"])
        // Within a minute: unchanged, so nothing is written.
        #expect(PortsStore.remember([port], in: first, now: t0 + 30) == first)
        #expect(PortsStore.remember([port], in: first, now: t0 + 90).first?.lastSeen == t0 + 90)
        // Non-project ports are ignored.
        port.category = .other
        #expect(PortsStore.remember([port], in: [], now: t0).isEmpty)
    }

    @Test func botProcessesByCwd() {
        let pairs = BotsStore.parseCwds("p12\nfcwd\nn/w/bot\np40\nfcwd\nn/w/other\n")
        #expect(pairs.map(\.0) == [12, 40])
        #expect(pairs.map(\.1) == ["/w/bot", "/w/other"])
    }

    @Test func quotesPathsForShellAndAppleScript() {
        #expect(TerminalLauncher.shellQuoted("/w/it's") == #"'/w/it'\''s'"#)
        #expect(TerminalLauncher.appleScriptString(#"say "hi" \ ok"#) == #""say \"hi\" \\ ok""#)
    }
}

@Suite struct ProjectGitTests {
    @Test func originURLFromConfig() {
        let config = """
        [core]
        \turl = nope
        [remote "upstream"]
        \turl = git@github.com:other/app.git
        [remote "origin"]
        \turl = git@github.com:me/app.git
        """
        #expect(ProjectGit.originURL(config: config) == "git@github.com:me/app.git")
    }

    @Test func remotesBecomeWebPages() {
        #expect(ProjectGit.webURL(remote: "git@github.com:me/app.git")?.absoluteString == "https://github.com/me/app")
        #expect(ProjectGit.webURL(remote: "https://github.com/me/app.git")?.absoluteString == "https://github.com/me/app")
        #expect(ProjectGit.webURL(remote: "https://user:token@gitlab.com/me/app")?.absoluteString == "https://gitlab.com/me/app")
        #expect(ProjectGit.webURL(remote: "ssh://git@bitbucket.org/me/app.git")?.absoluteString == "https://bitbucket.org/me/app")
        #expect(ProjectGit.webURL(remote: "/Users/me/bare.git") == nil)
    }

    @Test func lastCommitFromReflogLine() {
        let line = "484642e 29b1022 Me <me@x.com> 1791856272 +0700\tcommit: Add DeepSeek balance"
        let entry = ProjectGit.logEntry(line)
        #expect(entry?.message == "Add DeepSeek balance")
        #expect(entry?.date == Date(timeIntervalSince1970: 1791856272))
        #expect(ProjectGit.logEntry("a b Me <m> 1 +0000\tcommit (initial): First")?.message == "First")
        #expect(ProjectGit.logEntry("a b Me <m> 1 +0000\tcheckout: moving from main to x") == nil)
    }
}
