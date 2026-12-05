import Defaults
import Foundation
import KeyboardShortcuts

/// "Cỡ chữ": scales every text size in the notch.
nonisolated enum TextSize: String, CaseIterable, Defaults.Serializable {
    case small, medium, large

    var title: String {
        switch self {
        case .small: "Nhỏ"
        case .medium: "Vừa"
        case .large: "Lớn"
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .medium: 1
        case .large: 1.12
        }
    }
}

extension Defaults.Keys {
    static let textSize = Key<TextSize>("textSize", default: .medium)

    // Notch
    /// Open when the pointer rests on the notch. Off: shortcut only.
    static let hoverToOpen = Key<Bool>("hoverToOpen", default: true)
    /// Seconds the pointer must rest on the notch before it opens.
    static let hoverDelay = Key<Double>("hoverDelay", default: 0.15)
    /// What the closed notch's left wing may show, in priority order.
    static let wingMeeting = Key<Bool>("wingMeeting", default: true)
    static let wingMusic = Key<Bool>("wingMusic", default: true)
    static let wingDevices = Key<Bool>("wingDevices", default: true)

    // Draw
    /// Offer new screenshots (⌘⇧4…) for drawing. Off: the screenshot folder isn't watched at all.
    static let captureScreenshots = Key<Bool>("captureScreenshots", default: true)
    /// Offer images copied to the clipboard for drawing.
    static let captureClipboard = Key<Bool>("captureClipboard", default: true)

    /// CLAUDE_CONFIG_DIR of the account "Mở Claude Code" uses, picked in a project or in Settings.
    /// Nil: the first `claude-*` alias.
    static let claudeAccountDir = Key<String?>("claudeAccountDir")
    /// Minutes between AI usage requests per account. The refresh button ignores it.
    static let aiUsageInterval = Key<Int>("aiUsageInterval", default: 5)
    /// Percent at which an AI quota shows in the menu bar and notifies.
    static let usageWarnPercent = Key<Int>("usageWarnPercent", default: 80)
    static let usageNotifications = Key<Bool>("usageNotifications", default: true)
    /// Notify when claude-mem stops saving memories, falls behind, or recovers.
    static let claudeMemNotifications = Key<Bool>("claudeMemNotifications", default: true)
    /// Percent of a Codex window claude-mem may use before MyNotch warns. 0 turns it off.
    static let claudeMemCodexLimitPercent = Key<Int>("claudeMemCodexLimitPercent", default: 50)
    /// When claude-mem runs on DeepSeek: warn once this percent of the balance is left. 0 turns it off.
    static let claudeMemDeepSeekLeftPercent = Key<Int>("claudeMemDeepSeekLeftPercent", default: 20)
    /// Launch at login is switched on once, on the first run from ~/Applications.
    static let didSetUpLoginItem = Key<Bool>("didSetUpLoginItem", default: false)
    static let menuBarStyle = Key<MenuBarStyle>("menuBarStyle", default: .rings)
    /// Account ids left out of the menu bar. Superseded by `menuBarAccounts`; read once to carry the old choice over.
    static let menuBarHiddenAccounts = Key<[String]>("menuBarHiddenAccounts", default: [])
    /// Account ids shown in the menu bar, picked in Settings. Nil until the user picks.
    static let menuBarAccounts = Key<[String]?>("menuBarAccounts")
    /// Project paths pinned to the top of Projects, in pin order.
    static let pinnedProjects = Key<[String]>("pinnedProjects", default: [])
    /// Project paths left out of Projects unless searched for.
    static let hiddenProjects = Key<[String]>("hiddenProjects", default: [])
    /// When each project was last opened from MyNotch, by path.
    static let projectOpens = Key<[String: Date]>("projectOpens", default: [:])
    /// Also list CLI helpers, services, desktop apps and system agents.
    static let showAllPorts = Key<Bool>("showAllPorts", default: false)
    /// Port group titles folded to their header in Ports.
    static let collapsedPortGroups = Key<[String]>("collapsedPortGroups", default: ["Services", "Apps & system"])
    /// Project servers seen listening, newest first, so a stopped one can be started again.
    static let recentPorts = Key<[RecentPort]>("recentPorts", default: [])
}

extension KeyboardShortcuts.Name {
    /// Clipboard history, replacing Raycast's ⌘⇧V.
    static let clipboardHistory = Self("clipboardHistory", default: .init(.v, modifiers: [.command, .shift]))
    /// Opens or closes the notch on the last tab.
    static let toggleNotch = Self("toggleNotch", default: .init(.n, modifiers: [.control, .option]))
    /// ⌃⌥D: ⌥⌘D is taken by macOS (Dock hiding).
    static let togglePanel = Self("togglePanel", default: .init(.d, modifiers: [.control, .option]))
    /// Opens the panel on Projects with the search field focused.
    static let openProjects = Self("openProjects", default: .init(.p, modifiers: [.control, .option]))
    /// The screen colour sampler, from any app; the HEX lands on the clipboard.
    static let pickColor = Self("pickColor", default: .init(.c, modifiers: [.control, .option]))
    /// Drag a screen region; its text (OCR) lands on the clipboard.
    static let grabText = Self("grabText", default: .init(.t, modifiers: [.control, .option]))

    static let openCalendar = Self("openCalendar", default: .init(.l, modifiers: [.control, .option]))

    /// Opens the notch on this tab, from any app. Ports, Projects and Clipboard keep the names
    /// they had before, so shortcuts already set carry over; the rest start unset.
    static func openTab(_ tab: NotchTab) -> Self {
        switch tab {
        case .calendar: .openCalendar
        case .ports: .togglePanel
        case .projects: .openProjects
        case .clipboard: .clipboardHistory
        default: Self("openTab.\(tab.rawValue)")
        }
    }
}

/// Which accounts the menu bar shows. Until the user picks, the quota accounts they
/// had not hidden (the old setting), so updating MyNotch doesn't change the menu bar.
enum MenuBarSelection {
    static func ids(accounts: [AIAccount]) -> [String] {
        if let chosen = Defaults[.menuBarAccounts] { return chosen }
        let hidden = Set(Defaults[.menuBarHiddenAccounts])
        return accounts.filter { $0.auth == .subscription && !hidden.contains($0.id) }.map(\.id)
    }
}

/// Warning thresholds as "used" fractions, 0...1.
enum UsageThresholds {
    /// Claude and Codex quotas.
    static var quota: Double { Double(Defaults[.usageWarnPercent]) / 100 }

    /// The DeepSeek balance, which only claude-mem spends: set by the "claude-mem limit" row.
    /// Off means only running out notifies.
    static var deepSeek: Double {
        let left = Defaults[.claudeMemDeepSeekLeftPercent]
        return left > 0 ? 1 - Double(left) / 100 : 1
    }

    static func warnAt(for account: AIAccount) -> Double {
        account.provider == .deepseek ? deepSeek : quota
    }
}
