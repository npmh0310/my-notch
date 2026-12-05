import Foundation

/// Antigravity IDE quota, per model.
///
/// While the IDE is open it runs a local server (`--hub-port=N --csrf_token=…` in its arguments);
/// `GetUserStatus` there returns each model's remaining share and reset time. No Keychain, no
/// Google token: when the IDE is closed the store keeps showing the last reading.
nonisolated enum AntigravityUsageClient {
    static let account = AIAccount(id: "antigravity", provider: .antigravity, name: "Antigravity", auth: .subscription)

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Applications/Antigravity IDE.app")
            || FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser.path + "/.gemini/antigravity-ide")
    }

    static func fetch() async throws -> UsageSnapshot {
        guard let (port, token) = server(in: try runningCommands()) else { throw UsageError.appNotRunning }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus")!,
                                 timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "x-codeium-csrf-token")
        request.httpBody = Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en"}}"#.utf8)

        let (body, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try parse(body)
        case 401, 403: throw UsageError.tokenExpired
        case let code: throw UsageError.http(code)
        }
    }

    /// Every process's full command line.
    private static func runningCommands() throws -> String {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axww", "-o", "command="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        try ps.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Port and CSRF token of the IDE's hub server, from `ps` output.
    static func server(in commands: String) -> (port: Int, token: String)? {
        for line in commands.split(separator: "\n") where line.contains("--hub-port=") && line.contains("--csrf_token=") {
            let args = line.split(separator: " ")
            func value(_ flag: String) -> String? {
                args.first { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) }
            }
            if let port = value("--hub-port=").flatMap(Int.init), let token = value("--csrf_token="), !token.isEmpty {
                return (port, token)
            }
        }
        return nil
    }

    static func parse(_ data: Data) throws -> UsageSnapshot {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UsageError.badResponse }
        let status = json["userStatus"] as? [String: Any]
        let configs = ((status?["cascadeModelConfigData"] as? [String: Any])?["clientModelConfigs"] as? [[String: Any]]) ?? []
        var seen = Set<String>()
        let windows = configs.compactMap { config -> UsageWindow? in
            guard let label = config["label"] as? String, let quota = config["quotaInfo"] as? [String: Any],
                  seen.insert(label).inserted else { return nil }
            // proto3 JSON leaves out a zero: no remainingFraction means none left.
            let remaining = (quota["remainingFraction"] as? Double) ?? 0
            return UsageWindow(title: label, used: min(max(1 - remaining, 0), 1),
                               resetsAt: (quota["resetTime"] as? String).flatMap(date))
        }
        guard !windows.isEmpty else { throw UsageError.badResponse }
        let plan = ((json["planInfo"] as? [String: Any])?["planName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return UsageSnapshot(account: account, plan: plan, windows: windows, updatedAt: .now, source: .officialAPI)
    }

    /// RFC 3339, with or without fractional seconds.
    private static func date(_ text: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}
