import Foundation

/// One row of the last "## Bảng task" table of <repo>/.git/ai/PLAN.md. Columns are found by header
/// (TASK, VIỆC, ACCOUNT, MODEL, DISPATCH, TRẠNG THÁI); a column the table lacks reads "".
nonisolated struct PlanTask: Identifiable, Hashable, Sendable {
    enum Tone: Sendable { case running, ok, fail, idle }

    var id: String
    var title: String
    var account: String
    var model: String
    var dispatch: String
    var status: String

    /// The row picked by `id`, else the newest one with a dispatch.
    static func picked(_ tasks: [PlanTask], id: String?) -> PlanTask? {
        tasks.first { $0.id == id } ?? tasks.last { $0.dispatchID != nil }
    }

    /// Every row of the last task table; [] without one.
    static func parse(markdown: String) -> [PlanTask] {
        guard let start = markdown.range(of: "## Bảng task", options: .backwards) else { return [] }
        let rows = markdown[start.upperBound...].split(separator: "\n")
            .drop { !$0.hasPrefix("|") }
            .prefix { $0.hasPrefix("|") }
            .map { row in
                row.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast()
                    .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "`*"))) }
            }
        guard rows.count > 2 else { return [] } // header and |---|, then data
        let header = rows[0].map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        func column(_ name: String) -> Int? { header.firstIndex { $0.hasPrefix(name) } }
        let (task, title, account, model, dispatch) = (column("task"), column("viec"), column("account"), column("model"), column("dispatch"))
        let status = column("trang thai") ?? header.count - 1
        return rows.dropFirst(2).map { cells in
            func cell(_ index: Int?) -> String { index.flatMap { cells.indices.contains($0) ? cells[$0] : nil } ?? "" }
            return PlanTask(id: cell(task ?? 0), title: cell(title), account: cell(account), model: cell(model),
                            dispatch: cell(dispatch), status: cell(status))
        }
    }

    /// The dispatch id of the DISPATCH cell ("w123", or the last of "w1, w2"); nil for "" and "-".
    var dispatchID: String? {
        dispatch.split { " ,".contains($0) }.last.map(String.init).flatMap { $0.first?.isLetter == true ? $0 : nil }
    }

    /// What the table shows: the live dispatch's state when there is one, else the plan's own words.
    func shown(dispatches: [FactoryDispatch]) -> (text: String, tone: Tone) {
        let lower = status.lowercased()
        let written: (text: String, tone: Tone) = (status.isEmpty ? "—" : status, lower.hasPrefix("done") || lower.hasPrefix("pass") ? .ok
            : lower.hasPrefix("fail") ? .fail : .idle)
        guard let id = dispatchID, let found = dispatches.first(where: { $0.id == id }) else { return written }
        if found.isLive { return ("đang chạy", .running) }
        if found.succeeded { return (found.outcome ?? "done", .ok) }
        switch found.outcome {
        case nil, "closed", "exited": return written
        case let outcome?: return (outcome, .fail)
        }
    }
}

/// A worker's answer file (~/.local/state/ai/results/<id>.md): RESULT, FILES, GATE, ISSUES, NOTE lines.
nonisolated struct FactoryResult: Hashable, Sendable {
    struct Line: Hashable, Sendable {
        /// "ISSUES", "NOTE", …; "" for a line of a file that has none of them.
        var tag: String
        var text: String
    }

    static let tags = ["RESULT", "FILES", "GATE", "ISSUES", "NOTE"]
    var word: String?
    /// Every tagged line but RESULT, in file order.
    var lines: [Line]

    init(markdown: String) {
        var word: String?
        var lines: [Line] = []
        for row in markdown.split(separator: "\n") {
            let trimmed = row.drop { "-*_ #".contains($0) }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let tag = trimmed[..<colon].filter(\.isLetter).uppercased()
            guard Self.tags.contains(tag) else { continue }
            let text = trimmed[trimmed.index(after: colon)...].drop { "*_ ".contains($0) }.trimmingCharacters(in: .whitespaces)
            if tag == "RESULT" { word = FactoryDispatch.resultWord(String(row)) ?? text } else { lines.append(Line(tag: tag, text: text)) }
        }
        // A file without any tag still shows its first lines.
        if word == nil, lines.isEmpty {
            lines = markdown.split(separator: "\n").prefix(6).map { Line(tag: "", text: String($0)) }
        }
        (self.word, self.lines) = (word, lines)
    }

    /// `state`: ai-worker's state folder (AgentsStore.factoryState).
    static func load(dispatch id: String, state: URL) -> FactoryResult? {
        (try? String(contentsOf: state.appending(path: "results/\(id).md"), encoding: .utf8)).map(FactoryResult.init(markdown:))
    }
}

nonisolated extension FactoryDispatch {
    /// The command that runs the dispatch again with the same spec, in the same worktree.
    var retryCommand: String {
        var command = "ai-worker \(agent) auto --kind \(kind) --spec ~/.local/state/ai/run/\(id).prompt.md --retry-of \(id)"
        if let worktree { command += " --worktree " + Self.shellQuoted("path:" + worktree) }
        return command
    }

    static func shellQuoted(_ text: String) -> String {
        text.allSatisfy { $0.isLetter || $0.isNumber || "/._-:+@~".contains($0) }
            ? text : "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// The last `bytes` of a log, from the start of a whole line: the log only grows.
    static func tail(of url: URL, bytes: Int = 64 * 1024) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return "" }
        defer { try? handle.close() }
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        guard start > 0, let newline = text.firstIndex(of: "\n") else { return text }
        return String(text[text.index(after: newline)...])
    }

    /// `ended(log:since:)` over the last 64 KB of dispatch-log.csv, which holds weeks of lines.
    static func ended(logFile: URL, since: Date) -> [FactoryDispatch] {
        ended(log: tail(of: logFile), since: since)
    }
}

/// What to tidy in a project: dispatches that ended without `ai-worker close`, and worktrees nobody works in.
nonisolated struct FactoryCleanup: Hashable, Sendable {
    struct Stray: Identifiable, Hashable, Sendable {
        var path: String
        /// Lines of `git status --short`; nil while unknown.
        var changes: Int?
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }

        func removeCommand(repo: String) -> String {
            "git -C \(FactoryDispatch.shellQuoted(repo)) worktree remove \(FactoryDispatch.shellQuoted(path))"
        }
    }

    var unclosed: [FactoryDispatch] = []
    var strays: [Stray] = []
    var isEmpty: Bool { unclosed.isEmpty && strays.isEmpty }

    /// Ended (by the CLI or the log) and still holding their active/<id> file or window.
    static func unclosed(_ dispatches: [FactoryDispatch]) -> [FactoryDispatch] {
        dispatches.filter { !$0.isLive && $0.outcome != "closed" }
    }

    /// Folders of <repo>.wt that no live dispatch works in.
    static func strays(folders: [String], live: [FactoryDispatch]) -> [String] {
        let busy = Set(live.filter(\.isLive).compactMap(\.worktree))
        return folders.filter { !busy.contains($0) }.sorted()
    }

    /// `project`: the repo's own dispatches; `all`: every dispatch, to know which worktrees are in use.
    static func load(repo: String, project: [FactoryDispatch], all: [FactoryDispatch]) async -> FactoryCleanup {
        let root = repo + ".wt"
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
            .filter { !$0.hasPrefix(".") }.map { root + "/" + $0 }
            .filter { var isDirectory: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &isDirectory) && isDirectory.boolValue }
        var found: [Stray] = []
        for path in strays(folders: folders, live: all) {
            found.append(Stray(path: path, changes: await gitStatus(path).count))
        }
        return FactoryCleanup(unclosed: unclosed(project), strays: found)
    }

    /// `git status --short` of a checkout, one entry per line; [] when clean or not a checkout.
    static func gitStatus(_ folder: String) async -> [String] {
        let result = try? await ShellRunner.run("/usr/bin/git", arguments: ["-C", folder, "status", "--short"])
        return result?.stdout.split(separator: "\n").map(String.init) ?? []
    }
}
