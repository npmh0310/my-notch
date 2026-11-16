import Foundation
import Observation

/// A long-running script the user starts when they need it, e.g. a chat bot.
nonisolated struct Bot: Identifiable, Hashable, Sendable {
    let name: String
    let path: String
    let command: String
    /// The executable it runs as, to find it with lsof whether MyNotch or a terminal started it.
    let process: String

    var id: String { path }

    var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/MyNotch/\(name).log")
    }

    static let all = [
        Bot(name: "summary-link",
            path: FileManager.default.homeDirectoryForCurrentUser.appending(path: "workspace/personal/summary-link").path,
            command: "bun start", process: "bun"),
    ]
}

/// Starts bots in the background (they keep running after MyNotch quits) and stops them.
@Observable
final class BotsStore {
    /// Bot path → pids of its processes.
    private(set) var running: [String: [Int32]] = [:]
    private(set) var busy: Set<String> = []

    func refresh() async {
        var found: [String: [Int32]] = [:]
        for process in Set(Bot.all.map(\.process)) {
            let result = try? await ShellRunner.run("/usr/sbin/lsof", arguments: ["-a", "-d", "cwd", "-c", process, "-Fpn"])
            for (pid, cwd) in Self.parseCwds(result?.stdout ?? "") { found[cwd, default: []].append(pid) }
        }
        running = found
    }

    func isRunning(_ bot: Bot) -> Bool { running[bot.path]?.isEmpty == false }

    func start(_ bot: Bot) async {
        busy.insert(bot.id)
        try? FileManager.default.createDirectory(at: bot.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let log = TerminalLauncher.shellQuoted(bot.logURL.path)
        let line = "cd \(TerminalLauncher.shellQuoted(bot.path)) && { echo \"--- $(date)\"; nohup \(bot.command); } >> \(log) 2>&1 &"
        _ = try? await ShellRunner.shell(line)
        try? await Task.sleep(for: .seconds(1))
        await refresh()
        busy.remove(bot.id)
    }

    func stop(_ bot: Bot) async {
        busy.insert(bot.id)
        // Every process in its folder: `bun start` and the child it spawns.
        for pid in running[bot.path] ?? [] { kill(pid, SIGTERM) }
        try? await Task.sleep(for: .seconds(1))
        await refresh()
        busy.remove(bot.id)
    }

    /// `lsof -Fpn` output ("p123", "n/cwd" pairs) → (pid, cwd).
    nonisolated static func parseCwds(_ output: String) -> [(Int32, String)] {
        var pairs: [(Int32, String)] = []
        var pid: Int32?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") { pid = Int32(line.dropFirst()) }
            if line.hasPrefix("n"), let pid { pairs.append((pid, String(line.dropFirst()))) }
        }
        return pairs
    }
}
