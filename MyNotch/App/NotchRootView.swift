import AppKit
import Defaults
import SwiftUI

/// Everything inside the notch window. Its size is the window's size (see NotchController).
struct NotchRootView: View {
    let model: NotchModel
    let dev: AppState
    let draw: DrawController
    let spotify: SpotifyStore
    let youtube: YouTubeStore
    let meetings: MeetingStore
    let todos: TodoStore
    let shelf: ShelfStore
    let downloads: DownloadsWatcher
    let clipboard: ClipboardStore
    let notes: NotesStore
    let pasteStack: PasteStack
    let keepAwake: KeepAwake
    let colorPicker: ColorPickerTool
    let timer: TimerTool
    let keyboardLock: KeyboardLock
    let onPasteClip: ([ClipboardStore.Clip]) -> Void
    let onOpenPeek: () -> Void
    let onClose: () -> Void

    /// Fonts read the text size when built, so a change rebuilds the views.
    @Default(.textSize) private var textSize

    var body: some View {
        let ear = model.mode == .collapsed ? NotchLayout.collapsedEar : NotchLayout.ear
        let window = NotchLayout.windowSize(notch: model.notchSize)
        VStack(spacing: 6) {
            content
                .padding(.horizontal, ear)
                .background(Color.black)
                .clipShape(NotchShape(topRadius: ear, bottomRadius: radius))
            if model.mode == .collapsed, let toast = model.toast {
                ToastPill(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { model.visibleSize = $0 }
            .frame(width: window.width, height: window.height, alignment: .top)
            .id(textSize)
            .environment(\.colorScheme, .dark)
    }

    private var radius: CGFloat {
        NotchLayout.radius(collapsedHeight: model.notchSize.height, isOpen: model.mode != .collapsed)
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .collapsed:
            CollapsedNotch(model: model, dev: dev, spotify: spotify, youtube: youtube, meetings: meetings, downloads: downloads,
                           pasteStack: pasteStack, timer: timer, todos: todos)
        case .peek:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.notchSize.height)
                PeekView(image: draw.pendingImage, onOpen: onOpenPeek) { draw.discardPending(); onClose() }
            }
            .frame(width: max(model.notchSize.width + 60, 260))
            .transition(.opacity)
        case .expanded:
            VStack(alignment: .leading, spacing: NotchLayout.gap) {
                // The camera housing covers this row; nothing goes in it.
                Color.clear.frame(height: model.notchSize.height - NotchLayout.gap)
                HStack(alignment: .top, spacing: NotchLayout.gap) {
                    NotchRail(selection: Binding(get: { model.tab }, set: { model.tab = $0 })) {
                        // The ↻ slot is kept on every tab so the rail never changes height.
                        tabActions.frame(width: 24, height: 24)
                        IconButton(symbol: "calendar", help: "Lịch · ⌃⌥L", tint: .primary) { model.tab = .calendar }
                            .background(RoundedRectangle(cornerRadius: DS.Radius.row)
                                .fill(model.tab == .calendar ? NotchLayout.Ink.selected : .clear))
                            .accessibilityLabel("Mở lịch")
                            .accessibilityAddTraits(model.tab == .calendar ? .isSelected : [])
                        settingsMenu
                    }
                    tabBody
                        .frame(width: NotchLayout.bodyWidth, height: NotchLayout.bodyHeight, alignment: .topLeading)
                        .clipped()
                }
            }
            .padding([.horizontal, .bottom], NotchLayout.padding)
            .frame(width: NotchLayout.width)
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
    }

    /// Every tab fills the same fixed body; long lists scroll inside it.
    @ViewBuilder private var tabBody: some View {
        switch model.tab {
        case .calendar:
            CalendarCard()
        case .media:
            MediaView(spotify: spotify, youtube: youtube, todos: todos)
        case .draw:
            DrawView(editor: draw.editor, actions: draw)
        case .shelf:
            ShelfView(store: shelf, downloads: downloads)
        case .clipboard:
            ClipboardView(store: clipboard, pasteStack: pasteStack, openRequest: model.clipboardFocus, onPaste: onPasteClip)
        case .notes:
            NotesView(store: notes) { model.holdOpen = $0 }
        case .ports:
            PortsView(store: dev.ports, lastRefreshed: dev.scheduler.lastRefreshed)
        case .ai:
            AIUsageView(store: dev.aiUsage)
        case .tools:
            ToolsView(claudeMem: dev.claudeMem, bots: dev.bots, devices: dev.devices, keepAwake: keepAwake, colorPicker: colorPicker,
                      timer: timer, keyboardLock: keyboardLock, copy: { clipboard.copyText($0) })
        case .agents:
            AgentsView(projects: dev.agents.projects, liveDispatches: dev.agents.dispatches.filter(\.isLive).count,
                       maxWorkers: dev.agents.maxWorkers, quota: dev.aiUsage.snapshots.compactMapValues(\.headline),
                       accountNames: dev.agents.accountNames, onOpen: dev.agents.openTerminal(for:), onDecide: dev.agents.decide,
                       onOpenFactory: FactoryWindowController.isEnabled ? { [agents = dev.agents] in
                           onClose()
                           FactoryWindowController.shared.show(store: agents)
                       } : nil)
        case .projects:
            ProjectsView(store: dev.projects, ports: dev.ports, onOpen: onClose)
        case .settings:
            // Two columns of section cards; scrolls when a column is taller than the body.
            ScrollView {
                SettingsView(menuBarAccounts: dev.aiUsage.accounts
                    .map { MenuBarAccountOption(id: $0.id, title: $0.title, name: $0.name) },
                             defaultMenuBarAccounts: MenuBarSelection.ids(accounts: dev.aiUsage.accounts),
                             claudeMemOnDeepSeek: dev.aiUsage.accounts.contains(DeepSeekUsageClient.account))
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
        }
    }

    /// Commands of the current tab, above ⚙︎ at the foot of the rail.
    @ViewBuilder private var tabActions: some View {
        switch model.tab {
        case .calendar, .media, .settings, .shelf, .clipboard, .notes, .agents:
            EmptyView()
        case .draw:
            EmptyView()
        case .ports, .ai, .tools, .projects:
            RefreshButton(isRefreshing: dev.scheduler.isRefreshing) {
                Task { await dev.scheduler.refreshNow(force: true) }
            }
        }
    }

    private var settingsMenu: some View {
        IconButton(symbol: "gearshape", help: "Cài đặt · ⌘,", tint: .primary) { model.tab = .settings }
            .keyboardShortcut(",", modifiers: .command)
    }
}

/// The closed notch: reads the stores, NotchWings draws.
private struct CollapsedNotch: View {
    let model: NotchModel
    let dev: AppState
    let spotify: SpotifyStore
    let youtube: YouTubeStore
    let meetings: MeetingStore
    let downloads: DownloadsWatcher
    let pasteStack: PasteStack
    let timer: TimerTool
    let todos: TodoStore

    @Default(.wingMeeting) private var showMeeting
    @Default(.wingDownloads) private var showDownloads
    @Default(.wingMusic) private var showMusic
    @Default(.wingDevices) private var showDevices

    var body: some View {
        // Every second while a timer runs, so its wing counts down.
        TimelineView(.periodic(from: .now, by: timer.isRunning ? 1 : 30)) { context in
            NotchWings(notchSize: model.notchSize, left: left(now: context.date), rings: rings)
                .help(dev.menuBar.tooltip)
        }
    }

    /// AI quota in the style picked in Settings; "icon" there means hidden here.
    private var rings: NSImage? {
        let menuBar = dev.menuBar
        guard menuBar.style != .icon, !menuBar.wing.isEmpty else { return nil }
        return MenuBarRenderer.image(style: menuBar.style, items: menuBar.wing)
    }

    /// The most pressing thing first: a meeting about to start, a download, music, then a Bluetooth device's battery.
    private func left(now: Date) -> NotchWings.Left? {
        if pasteStack.isOn { return .stack(pasteStack.clips.count) }
        if timer.isActive { return .timer(TimerTool.format(timer.shown(at: now)), running: timer.isRunning) }
        let waiting = dev.agents.sessions.count { $0.state == .waiting }
        if waiting > 0 { return .agents(waiting) }
        if showMeeting, let text = meetings.next.flatMap({ MeetingTime.wing($0, now: now) }) { return .meeting(text) }
        if showDownloads, let download = downloads.headline { return .download(download.fraction) }
        if showMusic, spotify.track?.isPlaying == true { return .music(spotify.artwork) }
        if showMusic, youtube.track?.isPlaying == true { return .music(youtube.artwork) }
        if showDevices, let device = dev.devices.lowest { return .device(device) }
        let open = todos.items.count { !$0.isDone }
        return open > 0 ? .todos(open) : nil
    }
}

/// The wings beside the closed camera housing, always equally wide so the notch stays centred.
struct NotchWings: View {
    enum Left {
        case meeting(String)
        /// Artwork, nil while it loads.
        case music(NSImage?)
        /// A Bluetooth device's battery.
        case device(ConnectedDevice)
        /// 0…1 of the download nearest to done.
        case download(Double)
        /// Copy liên tục is on: how many copies wait for the one paste.
        case stack(Int)
        case timer(String, running: Bool)
        /// Agents waiting for you to approve something.
        case agents(Int)
        /// To-dos not done yet.
        case todos(Int)
    }

    let notchSize: CGSize
    let left: Left?
    /// AI quota rings.
    let rings: NSImage?

    static let wing: CGFloat = 72

    var body: some View {
        HStack(spacing: 0) {
            if left != nil || rings != nil {
                leftWing.frame(width: Self.wing, alignment: .leading).padding(.leading, DS.Space.s)
            }
            Color.clear.frame(width: notchSize.width)
            if left != nil || rings != nil {
                rightWing.frame(width: Self.wing, alignment: .trailing).padding(.trailing, DS.Space.s)
            }
        }
        .frame(height: notchSize.height)
    }

    @ViewBuilder private var leftWing: some View {
        switch left {
        case .meeting(let text):
            Label(text, systemImage: "video.fill")
                .font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                .foregroundStyle(DS.Palette.warning)
        case .music(let artwork):
            HStack(spacing: 6) {
                Artwork(image: artwork, size: notchSize.height - 12)
                Image(systemName: "waveform")
                    .font(.system(size: DS.text(11), weight: .semibold))
                    .foregroundStyle(NotchLayout.Ink.muted)
                    .symbolEffect(.variableColor.iterative, options: .repeat(.continuous))
            }
        case .stack(let count):
            Label("\(count)", systemImage: "square.stack.3d.up.fill")
                .font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                .foregroundStyle(DS.Palette.warning)
                .help("Copy liên tục · \(count) mục chờ ⌘V")
        case .download(let fraction):
            HStack(spacing: 5) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.2), lineWidth: 2)
                    Circle().trim(from: 0, to: fraction).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 13, height: 13)
                Text("\(Int(fraction * 100))%").font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                    .foregroundStyle(NotchLayout.Ink.muted)
            }
            .help("Đang tải về")
        case .timer(let text, let running):
            Label(text, systemImage: "timer")
                .font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                .foregroundStyle(running ? Color.accentColor : NotchLayout.Ink.muted)
                .help("Hẹn giờ")
        case .device(let device):
            Label("\(device.percent ?? 0)%", systemImage: device.symbol)
                .font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                .foregroundStyle((device.percent ?? 100) <= 20 ? DS.Palette.warning : NotchLayout.Ink.muted)
                .help("\(device.name) · \(device.battery ?? "")")
        case .agents(let count):
            HStack(spacing: 5) {
                Circle().fill(DS.Palette.warning).frame(width: 6, height: 6)
                Text("\(count)").font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                    .foregroundStyle(DS.Palette.warning)
            }
            .help("\(count) agent đang chờ duyệt")
        case .todos(let count):
            Label("\(count)", systemImage: "checklist")
                .font(.system(size: DS.text(11), weight: .semibold).monospacedDigit())
                .foregroundStyle(NotchLayout.Ink.muted)
                .help("\(count) việc chưa xong")
        case nil:
            // Nothing to show: the time keeps the left wing from looking empty beside the rings.
            Text(Date.now, style: .time)
                .font(.system(size: DS.text(12), weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder private var rightWing: some View {
        if let rings {
            Image(nsImage: rings).resizable().scaledToFit().frame(maxWidth: Self.wing, maxHeight: 18)
        }
    }
}

/// A new screenshot or copied image: click to draw on it.
struct PeekView: View {
    let image: NSImage?
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: DS.Space.xs) {
            Button(action: onOpen) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 220, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Bấm để vẽ lên ảnh")
            .accessibilityLabel("Mở ảnh chụp để chỉnh sửa")
            HStack {
                Text("Bấm ảnh để vẽ").font(.system(size: DS.text(11), weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button(action: onDismiss) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Bỏ ảnh này")
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.bottom, DS.Space.m)
    }
}

/// What was just copied, floating under the closed notch.
struct ToastPill: View {
    let toast: NotchToast

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = toast.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: toast.symbol).font(.system(size: DS.text(12), weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.14)))
                }
            }
            .frame(width: 20, height: 20)
            Text(toast.text)
                .font(.system(size: DS.text(13), weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 300, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            if let badge = toast.badge {
                Text(badge)
                    .font(.system(size: DS.text(13), weight: .semibold))
                    .foregroundStyle(toast.isAccent ? DS.Palette.warning : DS.Palette.success)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(Color.black))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}
