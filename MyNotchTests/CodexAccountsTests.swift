import Foundation
import Testing
@testable import MyNotch

@Suite struct CodexAccountsTests {
    @Test func discoversDefaultAndNamedProfilesWithoutReadingOtherDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex'" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for (folder, file) in [(".codex", "auth.json"), (".codex-npmh", "config.toml"),
                               (".codex-ngph", "auth.json"), (".codex-plugin-cache", "data.json"),
                               ("other", "auth.json")] {
            let dir = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data().write(to: dir.appendingPathComponent(file))
        }
        let accounts = CodexUsageClient.discover(in: root.path)
        #expect(accounts.map(\.name) == ["Codex", "ngph", "npmh"])
        #expect(Set(accounts.map(\.id)).count == 3)
        let escapedRoot = root.path.replacingOccurrences(of: "'", with: "'\\''")
        #expect(accounts.last?.loginCommand == "CODEX_HOME='\(escapedRoot)/.codex-npmh' codex")
    }

    @Test func liveAndFallbackSnapshotsKeepTheirProfile() throws {
        let account = AIAccount(id: "/tmp/.codex-npmh", provider: .codex, name: "npmh", auth: .subscription)
        let data = Data(#"{"plan_type":"team","rate_limit":{"primary_window":{"used_percent":3}}}"#.utf8)
        let live = try CodexUsageClient.parseLive(data, account: account)
        #expect(live.account.id == account.id)
        #expect(live.windows.first?.used == 0.03)
        let reading = CodexQuotaReading(date: .now, client: "CLI", session: 0.2, sessionResetsAt: nil,
                                        weekly: 0.1, weeklyResetsAt: nil)
        #expect(CodexUsageClient.snapshot(from: reading, plan: "Team", account: account).account.id == account.id)
    }

    @Test func logsAreIsolatedByProfile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appendingPathComponent("npmh/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let line = """
        {"timestamp":"2026-12-01T00:00:00Z","payload":{"rate_limits":{"primary":{"used_percent":20}}}}

        """
        try Data(line.utf8).write(to: sessions.appendingPathComponent("test.jsonl"))
        let cutoff = Date(timeIntervalSince1970: 0)
        let first = CodexQuotaLog(home: root.appendingPathComponent("npmh").path)
        let second = CodexQuotaLog(home: root.appendingPathComponent("ngph").path)
        #expect(await first.readings(since: cutoff).count == 1)
        #expect(await second.readings(since: cutoff).isEmpty)
    }
}
