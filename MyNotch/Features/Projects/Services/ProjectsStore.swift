import AppKit
import Defaults
import Foundation
import Observation

/// Projects under `~/workspace`, ordered by pins and recent work.
@Observable
final class ProjectsStore {
    private(set) var projects: [Project] = []
    private(set) var hasLoaded = false

    /// Copy a dropped file without overwriting an existing project file or removing the original.
    nonisolated static func copyFile(_ source: URL, into path: String) throws {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard source.isFileURL,
              try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        try FileManager.default.copyItem(at: source, to: URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent(source.lastPathComponent))
    }

    func refresh() async {
        let opened = Defaults[.projectOpens]
        projects = await Task.detached { ProjectScanner.scan(opened: opened) }.value
        hasLoaded = true
    }

    /// A new iTerm tab in the project.
    func open(_ project: Project) {
        Task { await TerminalLauncher.openTab(at: project.path) }
        recordOpen(project)
    }

    /// A new iTerm tab running the project's start script; closing the tab stops it.
    func start(_ project: Project, command: String) {
        Task { await TerminalLauncher.openTab(at: project.path, running: command) }
        recordOpen(project)
    }

    /// `bun start`, `pnpm run dev` … for the first of `scripts` that package.json has, runner picked by lockfile.
    nonisolated static func startCommand(at path: String, scripts: [String] = ["start"]) -> String? {
        guard let data = FileManager.default.contents(atPath: "\(path)/package.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defined = json["scripts"] as? [String: Any],
              let script = scripts.first(where: { defined[$0] != nil }) else { return nil }
        let runners = [("bun.lock", "bun"), ("bun.lockb", "bun"), ("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn")]
        let runner = runners.first { FileManager.default.fileExists(atPath: "\(path)/\($0.0)") }?.1 ?? "npm"
        return script == "start" ? "\(runner) start" : "\(runner) run \(script)"
    }

    enum CreateError: LocalizedError {
        case emptyName, exists(String)

        var errorDescription: String? {
            switch self {
            case .emptyName: "Tên chỉ được có chữ, số, dấu - _ ."
            case .exists(let path): "Đã có thư mục \((path as NSString).lastPathComponent) trong nhóm này"
            }
        }
    }

    /// Folder name for a typed project name: "My App 2" → "my-app-2". Never contains "/" or "..".
    nonisolated static func slug(_ name: String) -> String {
        let lowered = name.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "đ", with: "d")
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_.")
        let mapped = lowered.map { allowed.contains($0) ? $0 : "-" }
        let collapsed = String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-_."))
        return trimmed.contains("..") ? trimmed.replacingOccurrences(of: "..", with: "-") : trimmed
    }

    /// `~/workspace/<group>/<slug>` with `git init`, then listed and marked as just opened. Returns its path.
    func create(name: String, group: String) async throws -> String {
        let slug = Self.slug(name)
        // The group comes from the picker of existing groups; still refuse anything that isn't a plain folder name.
        guard !slug.isEmpty, !group.isEmpty, !group.contains("/"), group != "..", group != "." else { throw CreateError.emptyName }
        let path = "\(ProjectScanner.root)/\(group)/\(slug)"
        guard !FileManager.default.fileExists(atPath: path) else { throw CreateError.exists(path) }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        _ = try? await ShellRunner.run("/usr/bin/git", arguments: ["init", "-q", path])
        await refresh()
        if let project = projects.first(where: { $0.path == path }) { recordOpen(project) }
        return path
    }

    /// The user's Claude accounts, from `claude-*` aliases in their shell files, by name.
    nonisolated static var claudeAccounts: [(name: String, dir: String)] {
        ShellAliases.claudeConfigDirs(command: "claude")
            .map { (name: $0.value.replacingOccurrences(of: "claude-", with: ""), dir: $0.key) }
            .sorted { $0.name < $1.name }
    }

    /// The picked account, else the first one; nil when there are no aliases (plain `claude`).
    static var claudeAccount: (name: String, dir: String)? {
        let accounts = claudeAccounts
        return accounts.first { $0.dir == Defaults[.claudeAccountDir] } ?? accounts.first
    }

    /// Claude Code in a new iTerm tab, as the account whose config lives in `configDir`
    /// (like the user's `claude-vu` alias); nil runs the default login.
    func openClaude(_ project: Project, configDir: String?) {
        let command = configDir.map { "CLAUDE_CONFIG_DIR=\(TerminalLauncher.shellQuoted($0)) claude" } ?? "claude"
        Task { await TerminalLauncher.openTab(at: project.path, running: command, isServer: false) }
        recordOpen(project)
    }

    /// The project folder in an editor (VS Code, Cursor …).
    func open(_ project: Project, inApp bundleID: String) {
        Launcher.open(project.path, inApp: bundleID)
        recordOpen(project)
    }

    private func recordOpen(_ project: Project) {
        Defaults[.projectOpens][project.path] = .now
        // Keep the history to folders that still exist.
        let known = Set(projects.map(\.path))
        Defaults[.projectOpens] = Defaults[.projectOpens].filter { known.contains($0.key) }
        if let index = projects.firstIndex(of: project) { projects[index].lastActivity = .now }
    }

    func isPinned(_ project: Project) -> Bool {
        Defaults[.pinnedProjects].contains(project.path)
    }

    func toggleHidden(_ project: Project) {
        if Defaults[.hiddenProjects].contains(project.path) {
            Defaults[.hiddenProjects].removeAll { $0 == project.path }
        } else {
            Defaults[.hiddenProjects].append(project.path)
            Defaults[.pinnedProjects].removeAll { $0 == project.path }
        }
    }

    func togglePin(_ project: Project) {
        if isPinned(project) {
            Defaults[.pinnedProjects].removeAll { $0 == project.path }
        } else {
            Defaults[.pinnedProjects].append(project.path)
        }
    }
}
