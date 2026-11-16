import AppKit

/// Opens a folder in a new iTerm tab (a new window when iTerm has none), optionally running a command there.
/// Servers started from MyNotch share one tab: each one after the first is a new split pane in it.
/// Without iTerm, falls back to the first installed terminal (which only opens the folder).
enum TerminalLauncher {
    static let iTerm = "com.googlecode.iterm2"

    /// iTerm session id of the last server started, so the next one splits its tab.
    private static var serverSession: String?

    /// `isServer: false` for an interactive command (Claude Code): its own tab, never a split of the server tab.
    static func openTab(at path: String, running command: String? = nil, isServer: Bool = true) async {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: iTerm) != nil else {
            return Launcher.openInTerminal(path)
        }
        let reuse = command != nil && isServer ? serverSession : nil
        // osascript, not NSAppleScript: runs off the main thread. Long timeout because the
        // first run waits on the Automation permission prompt.
        let result = try? await ShellRunner.run("/usr/bin/osascript", arguments: ["-e", script(for: path, running: command, splitting: reuse)], timeout: .seconds(120))
        // Automation refused (Privacy & Security → Automation) or iTerm hung: still get there.
        guard let result, result.succeeded else { return Launcher.openInTerminal(path) }
        if command != nil, isServer { serverSession = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Prints the id of the session the command runs in. With `session`, splits that
    /// session's pane when it still exists, else opens a tab as usual.
    static func script(for path: String, running run: String? = nil, splitting session: String? = nil) -> String {
        let command = appleScriptString("cd \(shellQuoted(path)) && clear" + (run.map { " && \($0)" } ?? ""))
        return """
        tell application id "\(iTerm)"
            activate
            set target to missing value
            set wanted to \(appleScriptString(session ?? ""))
            if wanted is not "" then
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if (id of s) is wanted then
                                select w
                                tell t to select
                                tell s to set target to (split horizontally with default profile)
                            end if
                        end repeat
                    end repeat
                end repeat
            end if
            if target is missing value then
                if (count of windows) = 0 then
                    set target to current session of (create window with default profile)
                else
                    tell current window to set target to current session of (create tab with default profile)
                end if
            end if
            tell target
                select
                write text \(command)
            end tell
            return id of target
        end tell
        """
    }

    /// 'it'\''s' for the shell.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A double-quoted AppleScript literal.
    static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
