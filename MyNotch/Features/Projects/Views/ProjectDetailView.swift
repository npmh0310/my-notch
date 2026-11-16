import AppKit
import Defaults
import SwiftUI

/// One project: open it in a terminal or an editor, see its git state and running servers.
struct ProjectDetailView: View {
    let store: ProjectsStore
    let project: Project
    /// Dev servers running from this project's folder.
    let ports: [ListeningPort]
    let onOpened: () -> Void
    let onBack: () -> Void

    @State private var git: ProjectGit?
    @State private var startCommand: String?
    @State private var didCopyBranch = false
    @Default(.pinnedProjects) private var pinned
    @Default(.hiddenProjects) private var hidden
    @Default(.claudeAccountDir) private var accountDir

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            header
            // One label column, so every value starts on the same edge.
            VStack(alignment: .leading, spacing: DS.Space.m) {
                row("Claude Code", alignment: .center) {
                    // One soft track of small chips, like the drawing toolbar's groups.
                    FlowLayout(spacing: 0) {
                        if accounts.isEmpty {
                            AccountChip(title: "Mở", isSelected: true) { openClaude(nil) }
                                .keyboardShortcut(.defaultAction)
                        }
                        ForEach(accounts, id: \.dir) { account in
                            let isLast = account.dir == selected?.dir
                            AccountChip(title: account.name, isSelected: isLast) { openClaude(account.dir) }
                                .keyboardShortcut(isLast ? .defaultAction : nil)
                                .help("Mở Claude Code bằng \(account.name) trong tab iTerm mới" + (isLast ? " · ↩" : ""))
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
                    .fixedSize(horizontal: false, vertical: true)
                }
                row("Mở bằng", alignment: .center) { editors }
                if let message = git?.lastCommit {
                    let when = git?.lastCommitDate.map { " · \(RelativeTime.ago($0))" } ?? ""
                    row("Commit") {
                        Text(message + when).font(DS.Typography.body).lineLimit(2).truncationMode(.middle)
                    }
                }
                if !ports.isEmpty || startCommand != nil {
                    row("Đang chạy") { running }
                }
            }
        }
        .task(id: project.id) {
            let path = project.path
            git = await Task.detached { ProjectGit.read(path) }.value
            startCommand = await Task.detached { ProjectsStore.startCommand(at: path) }.value
        }
    }

    private var accounts: [(name: String, dir: String)] { ProjectsStore.claudeAccounts }

    private var selected: (name: String, dir: String)? {
        accounts.first { $0.dir == accountDir } ?? accounts.first
    }

    /// `.center` for rows of chips and icons, the text baseline for text values.
    private func row(_ label: String, alignment: VerticalAlignment = .firstTextBaseline,
                     @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: alignment, spacing: DS.Space.m) {
            // Narrower than InfoRow's label column: the widest label here is "Claude Code".
            Text(label).font(DS.Typography.caption).foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Name, where it lives and its branch; folder, remote, pin and hide as icons on the right.
    private var header: some View {
        let isPinned = pinned.contains(project.id)
        let isHidden = hidden.contains(project.id)
        return HStack(alignment: .top, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(project.name).font(DS.Typography.title).lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Text([project.group, project.parent].compactMap { $0 }.joined(separator: "/")).lineLimit(1)
                    if let branch = git?.branch {
                        ChipButton(title: didCopyBranch ? "Đã copy" : branch) {
                            Launcher.copy(branch)
                            didCopyBranch = true
                            Task { try? await Task.sleep(for: .seconds(1.2)); didCopyBranch = false }
                        }
                        .help("Copy tên nhánh")
                    }
                }
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: DS.Space.s)
            HStack(spacing: DS.Space.xxs) {
                IconButton(symbol: "folder", help: "Hiện trong Finder · \(Launcher.abbreviate(project.path))", tint: .primary) {
                    Launcher.revealInFinder(project.path)
                }
                if let web = git?.webURL {
                    IconButton(symbol: "arrow.up.right.square", help: "Mở \(web.host ?? "remote")", tint: .primary) { Launcher.openURL(web) }
                }
                if !isHidden {
                    IconButton(symbol: isPinned ? "pin.slash" : "pin", help: isPinned ? "Bỏ ghim" : "Ghim lên đầu", tint: .primary) {
                        store.togglePin(project)
                    }
                }
                IconButton(symbol: isHidden ? "eye" : "eye.slash", help: isHidden ? "Hiện lại trong danh sách" : "Ẩn khỏi danh sách",
                           tint: .primary) { store.toggleHidden(project) }
            }
        }
    }

    /// Claude Code in a new iTerm tab as that account, remembered as the one Enter uses next time.
    private func openClaude(_ dir: String?) {
        if let dir { accountDir = dir }
        open { store.openClaude(project, configDir: dir) }
    }

    /// Other ways to open the folder, as app icons.
    private var editors: some View {
        HStack(spacing: DS.Space.xs) {
            AppButton(title: "Terminal", app: iTermURL, fallbackSymbol: "terminal") { open { store.open(project) } }
            ForEach(Launcher.installedEditors, id: \.bundleID) { editor in
                AppButton(title: editor.name, app: editor.app, fallbackSymbol: "chevron.left.forwardslash.chevron.right") {
                    open { store.open(project, inApp: editor.bundleID) }
                }
            }
        }
    }

    /// Servers running from this folder, and the start script when there is one.
    private var running: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(ports) { port in
                HStack(spacing: DS.Space.s) {
                    Text(verbatim: ":\(port.port)").font(DS.Typography.mono)
                    Text([port.project?.framework, port.processName].compactMap { $0 }.joined(separator: " · "))
                        .font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: DS.Space.xs)
                    IconButton(symbol: "safari", help: "Mở \(port.url.absoluteString)") { Launcher.openURL(port.url) }
                }
                .frame(height: 24)
            }
            if let startCommand {
                Button { open { store.start(project, command: startCommand) } } label: {
                    Label(ports.isEmpty ? "Chạy \(startCommand)" : "Chạy thêm \(startCommand)", systemImage: "play.fill")
                }
                .buttonStyle(.plain)
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                .help("Chạy `\(startCommand)` trong một tab iTerm")
            }
        }
    }

    private var iTermURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalLauncher.iTerm)
    }

    private func open(_ action: () -> Void) {
        action()
        onOpened()
    }
}

/// An app's own icon as a small button, for "open in" choices.
private struct AppButton: View {
    let title: String
    let app: URL?
    let fallbackSymbol: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let app {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                } else {
                    Image(systemName: fallbackSymbol).font(.system(size: DS.text(13), weight: .medium))
                }
            }
            .frame(width: 20, height: 20)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? DS.Palette.selected : DS.Palette.hover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .help("Mở bằng \(title)")
        .accessibilityLabel("Mở bằng \(title)")
    }
}

/// One Claude account: opens Claude Code with it. The last one used is lit, with a small dot.
private struct AccountChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isSelected { Circle().fill(Color.accentColor).frame(width: 5, height: 5) }
                Text(title).font(.system(size: DS.text(12), weight: isSelected ? .semibold : .regular)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(isSelected ? Color.primary : isHovered ? Color.primary.opacity(0.85) : Color.secondary)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.14) : isHovered ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Small capsule button: the copyable branch.
private struct ChipButton: View {
    let title: String
    var tint: Color = .primary
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typography.badge)
                .lineLimit(1)
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(isHovered ? DS.Palette.hover.opacity(2) : DS.Palette.hover))
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}
