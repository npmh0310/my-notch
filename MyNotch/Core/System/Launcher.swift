import AppKit

/// Opens folders and URLs in the user's tools.
/// Preferred IDE/terminal become settings in M4; until then the first installed one wins.
enum Launcher {
    private static let editors = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.google.antigravity-ide", "dev.zed.Zed"]
    private static let shortNames = ["com.microsoft.VSCode": "VS Code", "com.todesktop.230313mzl4w4u92": "Cursor",
                                     "com.google.antigravity-ide": "Antigravity", "dev.zed.Zed": "Zed"]
    private static let terminals = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal"]

    static var editorName: String {
        editors.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            .flatMap { shortNames[$0] } ?? "Editor"
    }

    static func openInEditor(_ path: String) { open(path, withFirstOf: editors) }

    /// Every installed editor, in preference order: name, bundle id, app location (for its icon).
    static var installedEditors: [(name: String, bundleID: String, app: URL)] {
        editors.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (shortNames[id] ?? id, id, $0) }
        }
    }

    static func open(_ path: String, inApp bundleID: String) { open(path, withFirstOf: [bundleID]) }
    static func openInTerminal(_ path: String) { open(path, withFirstOf: terminals) }

    /// Brings the terminal forward without opening anything in it; iTerm2 first, as it shows the
    /// factory's tmux windows as tabs (`tmux -CC`).
    static func activateTerminal() {
        guard let app = (["com.googlecode.iterm2"] + terminals).lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func revealInFinder(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    static func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// "~/workspace/app" instead of "/Users/me/workspace/app".
    static func abbreviate(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private static func open(_ path: String, withFirstOf bundleIDs: [String]) {
        guard let app = bundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first else {
            revealInFinder(path)
            return
        }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
