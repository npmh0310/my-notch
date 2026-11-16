import Foundation

/// Branch, remote and last commit of a project, read from `.git` files: no `git` process.
nonisolated struct ProjectGit: Sendable, Equatable {
    var branch: String?
    /// Web page of the `origin` remote, e.g. https://github.com/me/app.
    var webURL: URL?
    var lastCommit: String?
    var lastCommitDate: Date?

    static func read(_ path: String) -> ProjectGit? {
        guard FileManager.default.fileExists(atPath: "\(path)/.git") else { return nil }
        var git = ProjectGit(branch: ProjectResolver.gitBranch(repoRoot: path))
        if let config = try? String(contentsOfFile: "\(path)/.git/config", encoding: .utf8) {
            git.webURL = originURL(config: config).flatMap(webURL(remote:))
        }
        if let line = lastLine(of: "\(path)/.git/logs/HEAD"), let entry = logEntry(line) {
            (git.lastCommit, git.lastCommitDate) = (entry.message, entry.date)
        }
        return git
    }

    /// `url = …` under `[remote "origin"]`.
    static func originURL(config: String) -> String? {
        var inOrigin = false
        for line in config.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { inOrigin = line == "[remote \"origin\"]"; continue }
            if inOrigin, line.hasPrefix("url"), let eq = line.firstIndex(of: "=") {
                return line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// `git@github.com:me/app.git` or `https://github.com/me/app.git` → https://github.com/me/app.
    static func webURL(remote: String) -> URL? {
        var text = remote
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        if let at = text.firstIndex(of: "@"), !text.contains("://") {
            text = "https://" + text[text.index(after: at)...].replacingOccurrences(of: ":", with: "/")
        } else if text.hasPrefix("ssh://") {
            text = "https://" + (text.dropFirst(6).split(separator: "@").last.map(String.init) ?? "")
        }
        // Credentials in an https remote never reach the button.
        guard var components = URLComponents(string: text), components.scheme?.hasPrefix("http") == true else { return nil }
        components.user = nil
        components.password = nil
        return components.url
    }

    /// `<old> <new> Name <email> 1791856272 +0700\tcommit: message` → ("message", date).
    /// Only commits count: a checkout or pull is not "the last commit".
    static func logEntry(_ line: String) -> (message: String, date: Date)? {
        let parts = line.split(separator: "\t", maxSplits: 1)
        guard parts.count == 2, let action = parts[1].split(separator: ":", maxSplits: 1).first,
              action.hasPrefix("commit"),
              let seconds = parts[0].split(separator: " ").dropLast().last.flatMap({ Double($0) })
        else { return nil }
        let message = parts[1].dropFirst(action.count + 1).trimmingCharacters(in: .whitespaces)
        return (message, Date(timeIntervalSince1970: seconds))
    }

    /// The reflog only grows; read just its end.
    private static func lastLine(of path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        return text.split(whereSeparator: \.isNewline).last { $0.contains("\tcommit") }.map(String.init)
    }
}
