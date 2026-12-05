import AppKit
import Defaults
import Observation

/// Everyday tabs first, then the dev ones (Projects, Ports, AI) below a divider in the rail.
nonisolated enum NotchTab: String, CaseIterable, Identifiable, Defaults.Serializable {
    case media, clipboard, notes, shelf, draw, tools, projects, ports, ai, agents
    /// Footer buttons, outside the numbered tabs.
    case calendar, settings

    var id: Self { self }

    /// Agents is last so the older tabs keep their ⌘ numbers; it takes ⌘0.
    static let bar: [NotchTab] = [.media, .clipboard, .notes, .shelf, .draw, .tools, .projects, .ports, .ai, .agents]
    /// The rail draws a divider above this one.
    static let firstDevTab: NotchTab = .projects

    var title: String {
        switch self {
        case .calendar: "Lịch"
        case .media: "Nhạc & việc"
        case .draw: "Vẽ"
        case .shelf: "Kệ file"
        case .clipboard: "Clipboard"
        case .notes: "Ghi chú"
        case .ports: "Ports"
        case .ai: "AI"
        case .tools: "Tools"
        case .projects: "Projects"
        case .agents: "Agents"
        case .settings: "Cài đặt"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .media: "music.note"
        case .draw: "pencil.and.outline"
        case .shelf: "tray.full"
        case .clipboard: "doc.on.clipboard"
        case .notes: "note.text"
        case .ports: "network"
        case .ai: "sparkles"
        case .tools: "wrench.and.screwdriver"
        case .projects: "folder"
        case .agents: "terminal"
        case .settings: "gearshape"
        }
    }
}

extension Defaults.Keys {
    /// With several screens, the notch sits on the one the pointer is on.
    static let followMouseScreen = Key<Bool>("followMouseScreen", default: true)
    static let lastNotchTab = Key<NotchTab>("lastNotchTab", default: .media)
}

/// What the notch shows. The controller turns this into a window frame; the views draw it.
@Observable
final class NotchModel {
    enum Mode: Equatable {
        case collapsed
        /// A new screenshot or copied image, shown small under the notch for a few seconds.
        case peek
        case expanded
    }

    var mode: Mode = .collapsed
    /// A pill under the closed notch: what was just copied, paste-stack status.
    var toast: NotchToast?
    /// The app that was in front when the notch opened: Clipboard pastes into it.
    var pasteTarget: NSRunningApplication?
    /// Bumped by ⌘⇧V so Clipboard's search field takes focus.
    var clipboardFocus = 0
    var tab: NotchTab {
        didSet {
            Defaults[.lastNotchTab] = tab
            if tab != oldValue { onTabChange?(tab) }
        }
    }
    @ObservationIgnored var onTabChange: ((NotchTab) -> Void)?
    /// The Touch ID / password dialog is up: it takes focus and clicks, which must not close the notch.
    @ObservationIgnored var holdOpen = false
    /// Size of the camera housing (or the fake one on a screen without a notch).
    var notchSize = CGSize(width: 200, height: 32)
    /// Size of the black shape right now, reported by the view. The window is bigger than the
    /// shape; outside it the window lets clicks through (NotchController.updateMousePassThrough).
    @ObservationIgnored var visibleSize = CGSize(width: 200, height: 32)

    init() {
        tab = Defaults[.lastNotchTab]
    }
}

/// "[app icon] text … Đã chép": a pill floating under the closed notch for a moment.
struct NotchToast: Equatable {
    var text: String
    /// The app it came from; without one, `symbol` shows.
    var icon: NSImage?
    var symbol = "doc.on.clipboard"
    /// The word on the right: "Đã chép" in green, or in orange when `isAccent` ("Thêm #3").
    var badge: String?
    var isAccent = false

    /// The front app's icon, for something just copied there.
    static func fromFrontApp(_ text: String, badge: String?, isAccent: Bool = false) -> NotchToast {
        NotchToast(text: text, icon: NSWorkspace.shared.frontmostApplication?.icon, badge: badge, isAccent: isAccent)
    }
}

/// Where the notch sits on a screen.
enum NotchGeometry {
    /// Cover both visible wings without making a toast below the notch a hover trigger.
    static func hoverRect(screenFrame: CGRect, notchSize: CGSize, visibleWidth: CGFloat) -> CGRect {
        let width = max(notchSize.width, visibleWidth)
        return CGRect(x: screenFrame.midX - width / 2, y: screenFrame.maxY - notchSize.height - 2,
                      width: width, height: notchSize.height + 2)
    }

    /// The built-in screen when it has a notch, otherwise the main screen; with "follow the
    /// mouse" on, the screen the pointer is on.
    static func screen() -> NSScreen? {
        if Defaults[.followMouseScreen], let screen = screenUnderMouse() { return screen }
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    static func screenUnderMouse() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    /// Camera housing size. Screens without one get a pill as tall as the menu bar.
    static func notchSize(screenWidth: CGFloat, safeTop: CGFloat, leftArea: CGFloat?, rightArea: CGFloat?,
                          menuBarHeight: CGFloat) -> CGSize {
        if safeTop > 0, let leftArea, let rightArea {
            return CGSize(width: screenWidth - leftArea - rightArea, height: safeTop)
        }
        return CGSize(width: 200, height: max(menuBarHeight, 24))
    }

    static func notchSize(of screen: NSScreen) -> CGSize {
        notchSize(screenWidth: screen.frame.width,
                  safeTop: screen.safeAreaInsets.top,
                  leftArea: screen.auxiliaryTopLeftArea?.width,
                  rightArea: screen.auxiliaryTopRightArea?.width,
                  menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY)
    }
}
