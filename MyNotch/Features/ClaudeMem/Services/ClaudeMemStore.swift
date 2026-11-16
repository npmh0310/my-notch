import Foundation
import Observation

/// claude-mem's health. Everything is local (files, a localhost request), so it
/// refreshes on every tick without throttling.
@Observable
final class ClaudeMemStore {
    private(set) var signals = ClaudeMemSignals()
    private(set) var assessment = ClaudeMemAssessment(status: .ok, summary: "Checking…")
    private(set) var updatedAt: Date?
    /// Claude Code config dirs that have the plugin installed → whether it is enabled there.
    private(set) var pluginAccounts: [String: Bool] = [:]

    @ObservationIgnored var onUpdate: (() -> Void)?
    /// Whether the provider it runs on ran out of prepaid credit; set by AppState.
    @ObservationIgnored var outOfCredit: () -> Bool = { false }
    @ObservationIgnored private var inFlight: Task<Void, Never>?

    var isInstalled: Bool { signals.isInstalled }

    func refresh() async {
        if let inFlight { return await inFlight.value }
        let task = Task {
            let signals = await ClaudeMemHealth.read(outOfCredit: outOfCredit())
            self.signals = signals
            pluginAccounts = Self.readPluginAccounts()
            assessment = ClaudeMemHealth.assess(signals)
            updatedAt = .now
            onUpdate?()
        }
        inFlight = task
        await task.value
        inFlight = nil
    }

    static let pluginID = "claude-mem@thedotmack"

    var isPluginEnabled: Bool { pluginAccounts.values.contains(true) }

    /// Turns the plugin off (or back on) in every Claude Code account; off also stops the worker,
    /// since only the plugin's hooks would start it again. New sessions pick it up.
    func setPluginEnabled(_ enabled: Bool) async {
        for dir in pluginAccounts.keys {
            let command = "CLAUDE_CONFIG_DIR=\(TerminalLauncher.shellQuoted(dir)) claude plugin \(enabled ? "enable" : "disable") --scope user \(Self.pluginID)"
            _ = try? await ShellRunner.shell(command, timeout: .seconds(30))
        }
        if !enabled, let pid = signals.worker?.pid { kill(pid, SIGTERM) }
        await refresh()
    }

    private static func readPluginAccounts() -> [String: Bool] {
        ClaudeAccountDiscovery.discover().reduce(into: [:]) { result, account in
            guard let data = FileManager.default.contents(atPath: "\(account.configDir)/settings.json"),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let enabled = (json["enabledPlugins"] as? [String: Any])?[pluginID] as? Bool else { return }
            result[account.configDir] = enabled
        }
    }

    var logURL: URL {
        let day = Date.now.formatted(.iso8601.year().month().day())
        return URL(fileURLWithPath: "\(ClaudeMemFiles.home)/logs/claude-mem-\(day).log")
    }

    var settingsPath: String { "\(ClaudeMemFiles.home)/settings.json" }

    var viewerURL: URL? {
        signals.worker.flatMap { URL(string: "http://127.0.0.1:\($0.port)/") }
    }
}
