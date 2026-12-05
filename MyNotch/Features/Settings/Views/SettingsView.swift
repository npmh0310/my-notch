import Defaults
import KeyboardShortcuts
import SwiftUI

/// An account that can be shown in the menu bar.
struct MenuBarAccountOption: Identifiable {
    let id: String
    let title: String
    /// Short form for the dropdown's label: "hoang", "Codex".
    let name: String
}

struct SettingsView: View {
    var menuBarAccounts: [MenuBarAccountOption] = []
    /// What the menu bar shows while the user hasn't picked yet.
    var defaultMenuBarAccounts: [String] = []
    /// claude-mem's observer runs on DeepSeek instead of the Codex login.
    var claudeMemOnDeepSeek = false

    @Default(.menuBarStyle) private var menuBarStyle
    @Default(.menuBarAccounts) private var chosenAccounts
    @Default(.aiUsageInterval) private var aiUsageInterval
    @Default(.usageWarnPercent) private var usageWarnPercent
    @Default(.usageNotifications) private var usageNotifications
    @Default(.claudeMemNotifications) private var claudeMemNotifications
    @Default(.claudeMemCodexLimitPercent) private var claudeMemCodexLimitPercent
    @Default(.claudeMemDeepSeekLeftPercent) private var claudeMemDeepSeekLeftPercent

    @Default(.claudeAccountDir) private var claudeAccountDir
    @Default(.hoverToOpen) private var hoverToOpen
    @Default(.textSize) private var textSize
    @Default(.followMouseScreen) private var followMouseScreen
    @Default(.systemAlerts) private var systemAlerts
    @Default(.hoverDelay) private var hoverDelay
    @Default(.wingMeeting) private var wingMeeting
    @Default(.wingMusic) private var wingMusic
    @Default(.wingDevices) private var wingDevices
    @Default(.captureScreenshots) private var captureScreenshots
    @Default(.captureClipboard) private var captureClipboard
    @Default(.shelfAddsDownloads) private var shelfAddsDownloads
    @Default(.wingDownloads) private var wingDownloads
    @Default(.clipboardLimit) private var clipboardLimit
    @Default(.copiedPill) private var copiedPill

    /// Two columns of small sections: how the notch behaves on the left, what it reports on the right.
    var body: some View {
        HStack(alignment: .top, spacing: NotchLayout.gap) {
            VStack(spacing: NotchLayout.gap) {
                general
                shortcuts
                closedNotch
                drawing
                shelfSection
            }
            VStack(spacing: NotchLayout.gap) {
                clipboardSection
                claude
                aiQuota
                claudeMem
                about
            }
        }
    }

    // MARK: - Sections

    private var general: some View {
        SettingsSection(title: "Chung", symbol: "gearshape") {
            LaunchAtLoginRow()
            SettingRow(title: "Cỡ chữ") {
                Picker("", selection: $textSize) {
                    ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingRow(title: "Mở khi rê chuột lên tai thỏ") { toggle($hoverToOpen) }
            SettingRow(title: "Nhiều màn hình: theo chuột") { toggle($followMouseScreen) }
            if hoverToOpen {
                SettingRow(title: "Độ nhạy") {
                    Picker("", selection: $hoverDelay) {
                        Text("Nhanh").tag(0.05)
                        Text("Vừa").tag(0.15)
                        Text("Chậm").tag(0.4)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Chuột phải nằm yên trên tai thỏ bao lâu thì mới mở")
                }
            }
        }
    }

    /// Every global shortcut in one place: the notch, then one per tab.
    private var shortcuts: some View {
        SettingsSection(title: "Phím tắt", symbol: "command") {
            SettingRow(title: "Mở / đóng tai thỏ") { KeyboardShortcuts.Recorder(for: .toggleNotch) }
            SettingRow(title: "Lấy mã màu") { KeyboardShortcuts.Recorder(for: .pickColor) }
            SettingRow(title: "Chép chữ trong vùng chọn") { KeyboardShortcuts.Recorder(for: .grabText) }
            ForEach(NotchTab.allCases) { tab in
                SettingRow(title: "Mở \(tab.title)") { KeyboardShortcuts.Recorder(for: .openTab(tab)) }
            }
            Note("Bấm vào ô rồi gõ tổ hợp phím, ✕ để bỏ; bấm lại khi đang ở tab đó thì đóng. Khi tai thỏ đang mở: ⌘1–⌘9, ⌘0 chuyển tab, ⌃Tab tab kế, Esc đóng, ⌘, Cài đặt. Ghi chú: ⌘N. Clipboard: ↑ ↓ ↩, ⌘ + bấm chọn nhiều. Vẽ: ⌥1–⌥6 đổi công cụ.")
        }
    }

    private var closedNotch: some View {
        SettingsSection(title: "Tai thỏ khi đóng", symbol: "rectangle.topthird.inset.filled") {
            SettingRow(title: "Quota AI") {
                Picker("", selection: $menuBarStyle) {
                    Text("Vòng").tag(MenuBarStyle.rings)
                    Text("%").tag(MenuBarStyle.percent)
                    Text("Ẩn").tag(MenuBarStyle.icon)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if menuBarStyle != .icon, !menuBarAccounts.isEmpty {
                SettingRow(title: "Tài khoản hiển thị") {
                    Menu(menuBarSummary) {
                        ForEach(menuBarAccounts) { account in
                            Toggle(account.title, isOn: shownBinding(account.id))
                        }
                    }
                    .menuStyle(.button).clickableCursor().fixedSize()
                }
            }
            Text("Bên trái hiện, theo thứ tự ưu tiên").font(DS.Typography.caption).foregroundStyle(.secondary)
            SettingRow(title: "Cuộc họp còn ≤ 15 phút") { toggle($wingMeeting) }
            SettingRow(title: "Nhạc đang phát") { toggle($wingMusic) }
            SettingRow(title: "Pin thiết bị Bluetooth") { toggle($wingDevices) }
            SettingRow(title: "Báo sạc, pin yếu, mất mạng") { toggle($systemAlerts) }
        }
    }

    private var drawing: some View {
        SettingsSection(title: "Vẽ", symbol: "pencil.and.outline") {
            SettingRow(title: "Bắt ảnh chụp màn hình") { toggle($captureScreenshots) }
            SettingRow(title: "Bắt ảnh vừa copy") { toggle($captureClipboard) }
            Note("Ảnh mới hiện dưới tai thỏ vài giây, bấm vào để vẽ. Tắt bắt ảnh chụp thì MyNotch không đọc thư mục ảnh chụp nữa.")
        }
    }

    private var shelfSection: some View {
        SettingsSection(title: "Kệ file", symbol: "tray.full") {
            SettingRow(title: "File tải xong tự lên kệ") { toggle($shelfAddsDownloads) }
            SettingRow(title: "Hiện % tải ở tai thỏ") { toggle($wingDownloads) }
            Note("Kéo file lên tai thỏ là kệ mở ra. Kệ chỉ nhớ đường dẫn, không chép file.")
        }
    }

    private var clipboardSection: some View {
        SettingsSection(title: "Clipboard", symbol: "doc.on.clipboard") {
            SettingRow(title: "Giữ lại") {
                Picker("", selection: $clipboardLimit) {
                    ForEach([20, 50, 100, 200], id: \.self) { Text("\($0) mục").tag($0) }
                }
                .labelsHidden().clickableCursor().fixedSize()
            }
            SettingRow(title: "Hiện \"Đã chép\" mỗi lần copy") { toggle($copiedPill) }
            Note("⌘⇧V mở lịch sử, ↑ ↓ chọn, ↩ dán thẳng vào app đang dùng (cần quyền Trợ năng). Nếu Raycast cũng dùng ⌘⇧V, bỏ phím đó trong Raycast.")
            Note("⌃ hai lần: Copy liên tục, copy nhiều thứ rồi ⌘V dán tất cả một lần (cần quyền Trợ năng).")
            Note("Lịch sử chỉ nằm trong bộ nhớ, tắt app là hết; mục đã ghim thì còn. Mật khẩu từ trình quản lý mật khẩu không bao giờ được ghi lại.")
        }
    }

    @ViewBuilder private var claude: some View {
        if !ProjectsStore.claudeAccounts.isEmpty {
            SettingsSection(title: "Claude Code", symbol: "sparkles") {
                SettingRow(title: "Tài khoản mặc định") {
                    Picker("", selection: Binding(get: { claudeAccountDir ?? ProjectsStore.claudeAccount?.dir ?? "" },
                                                  set: { claudeAccountDir = $0 })) {
                        ForEach(ProjectsStore.claudeAccounts, id: \.dir) { Text($0.name).tag($0.dir) }
                    }
                    .labelsHidden().clickableCursor().fixedSize()
                }
                Note("Enter trong Projects mở bằng tài khoản này; bấm tài khoản khác là đổi luôn.")
            }
        }
    }

    private var aiQuota: some View {
        SettingsSection(title: "Quota AI", symbol: "chart.bar") {
            SettingRow(title: "Cập nhật mỗi") {
                Picker("", selection: $aiUsageInterval) {
                    Text("1 phút").tag(1)
                    Text("5 phút").tag(5)
                    Text("15 phút").tag(15)
                    Text("30 phút").tag(30)
                }
                .labelsHidden().clickableCursor().fixedSize()
            }
            SettingRow(title: "Cảnh báo khi dùng tới") {
                Picker("", selection: $usageWarnPercent) {
                    Text("70%").tag(70)
                    Text("80%").tag(80)
                    Text("90%").tag(90)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingRow(title: "Thông báo") {
                toggle($usageNotifications)
                    .onChange(of: usageNotifications) { _, enabled in
                        if enabled { Notifier.requestPermission() }
                    }
            }
        }
    }

    private var claudeMem: some View {
        SettingsSection(title: "claude-mem", symbol: "brain") {
            // Follows the account claude-mem's observer runs on.
            SettingRow(title: claudeMemOnDeepSeek ? "Báo khi số dư còn" : "Báo khi tự dùng hết") {
                Group {
                    if claudeMemOnDeepSeek {
                        Picker("", selection: $claudeMemDeepSeekLeftPercent) {
                            ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
                            Text("Không báo").tag(0)
                        }
                        .help("Báo khi số dư claude-mem đang dùng xuống dưới mức này so với lúc nạp gần nhất.")
                    } else {
                        Picker("", selection: $claudeMemCodexLimitPercent) {
                            Text("25%").tag(25)
                            Text("50%").tag(50)
                            Text("75%").tag(75)
                            Text("Không báo").tag(0)
                        }
                        .help("Báo khi riêng claude-mem đã dùng chừng này của một cửa sổ quota.")
                    }
                }
                .labelsHidden().clickableCursor().fixedSize()
            }
            SettingRow(title: "Thông báo") {
                toggle($claudeMemNotifications)
                    .onChange(of: claudeMemNotifications) { _, enabled in
                        if enabled { Notifier.requestPermission() }
                    }
            }
            .help("Khi nó ngừng lưu trí nhớ, chậm hơn 30 phút lúc bạn đang làm, hoặc chạy lại.")
        }
    }

    private var about: some View {
        HStack {
            AuthorLink()
            Spacer()
            Button("Thoát MyNotch") { NSApp.terminate(nil) }.controlSize(.small)
        }
        .padding(.horizontal, DS.Space.xs)
    }

    private func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn).labelsHidden().toggleStyle(NotchSwitch()).clickableCursor()
    }

    private var shownAccounts: [String] { chosenAccounts ?? defaultMenuBarAccounts }

    /// "hoang, vu", or a count when the names don't fit.
    private var menuBarSummary: String {
        let names = menuBarAccounts.filter { shownAccounts.contains($0.id) }.map(\.name)
        switch names.count {
        case 0: return "Không có"
        case 1...2: return names.joined(separator: ", ")
        default: return "\(names.count) tài khoản"
        }
    }

    private func shownBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { shownAccounts.contains(id) },
            set: { shown in
                var ids = shownAccounts.filter { $0 != id }
                if shown { ids.append(id) }
                chosenAccounts = ids
            }
        )
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Text(title).font(DS.Typography.body).lineLimit(2).layoutPriority(1)
            Spacer(minLength: DS.Space.s)
            control
        }
        .frame(minHeight: 26)
    }
}

/// A titled group of settings on a card.
private struct SettingsSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Label(title, systemImage: symbol)
                .font(.system(size: DS.text(12), weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, DS.Space.xxs)
            content
        }
        .padding(DS.Space.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous).fill(NotchLayout.Ink.surface))
    }
}

/// On is a blue track, off a grey one: the system switch looks the same both ways on black.
struct NotchSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.18))
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A grey line explaining the rows around it.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(DS.Typography.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Reads the real state from macOS each time, since the user can change it in System Settings too.
private struct LaunchAtLoginRow: View {
    @State private var isEnabled = LoginItem.isEnabled
    @State private var needsApproval = LoginItem.needsApproval

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            SettingRow(title: "Mở cùng máy") {
                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { enable in
                        LoginItem.setEnabled(enable)
                        isEnabled = LoginItem.isEnabled
                        needsApproval = LoginItem.needsApproval
                    }
                ))
                .labelsHidden()
                .toggleStyle(NotchSwitch())
                .controlSize(.small)
                .clickableCursor()
            }
            if needsApproval {
                Button("Cho phép MyNotch trong Cài đặt hệ thống › Mục đăng nhập") { LoginItem.openSystemSettings() }
                    .buttonStyle(.link)
                    .font(DS.Typography.caption)
                    .clickableCursor()
            } else if !LoginItem.isInstalled {
                Text("Đang chạy bản build. Chạy `make install` để bản cài mở cùng máy.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            isEnabled = LoginItem.isEnabled
            needsApproval = LoginItem.needsApproval
        }
    }
}

/// "MyNotch 0.1.0 · by npmh0310", linking to the author's GitHub.
private struct AuthorLink: View {
    var body: some View {
        Button {
            Launcher.openURL(AppInfo.authorURL)
        } label: {
            HStack(spacing: DS.Space.xs) {
                Text("MyNotch \(AppInfo.version) · by")
                Text(AppInfo.author).fontWeight(.semibold)
                Image(systemName: "arrow.up.right").font(.system(size: DS.text(9), weight: .semibold))
            }
            .font(DS.Typography.caption)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .help(AppInfo.authorURL.absoluteString)
    }
}
