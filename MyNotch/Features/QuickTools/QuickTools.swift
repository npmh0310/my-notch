import AppKit
import Observation
import SwiftUI

/// Keeps the Mac awake for a while with macOS's own `caffeinate`, so it ends even if MyNotch quits.
@Observable
final class KeepAwake {
    private(set) var until: Date?
    @ObservationIgnored private var process: Process?

    var isOn: Bool { until.map { $0 > Date() } ?? false }

    static let choices: [(title: String, minutes: Int)] = [("15 phút", 15), ("30 phút", 30), ("1 giờ", 60), ("2 giờ", 120), ("4 giờ", 240)]

    func start(minutes: Int) {
        stop()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -d display, -i idle; -t ends it on its own.
        process.arguments = ["-di", "-t", String(minutes * 60)]
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.process === ended else { return }
                    self.process = nil
                    self.until = nil
                }
            }
        }
        do {
            try process.run()
            self.process = process
            until = Date().addingTimeInterval(TimeInterval(minutes * 60))
        } catch {
            until = nil
        }
    }

    func stop() {
        process?.terminate()
        process = nil
        until = nil
    }
}

/// The system colour sampler (magnifier over the screen); the picked colour is copied as HEX.
@Observable
final class ColorPickerTool {
    private(set) var recent: [NSColor] = []
    @ObservationIgnored var onPick: ((String) -> Void)?

    func pick() {
        NSColorSampler().show { [weak self] color in
            guard let color else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let hex = ClipText.colorFormats(color).first else { return }
                    self.recent.removeAll { ClipText.colorFormats($0).first == hex }
                    self.recent.insert(color, at: 0)
                    if self.recent.count > 12 { self.recent.removeLast() }
                    self.onPick?(hex)
                }
            }
        }
    }
}

// MARK: - Detail views: header, a state card, choices, a note at the foot.

/// The big line at the top of a tool: what it's doing now, and the button that changes it.
struct ToolStateCard<Action: View>: View {
    let symbol: String
    let title: String
    var detail: String?
    let isOn: Bool
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: DS.text(18), weight: .medium))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Typography.title.monospacedDigit())
                if let detail { Text(detail).font(DS.Typography.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: DS.Space.s)
            action
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(isOn ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
    }
}

/// Equal-width choices in rows of `columns`.
struct ToolChoices: View {
    let title: String
    let options: [(id: String, title: String)]
    var columns = 3
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            GroupLabel(title: title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.s), count: columns), spacing: DS.Space.s) {
                ForEach(options, id: \.id) { option in
                    ToolChoiceButton(title: option.title) { pick(option.id) }
                }
            }
        }
    }
}

struct ToolChoiceButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typography.bodyMedium)
                .foregroundStyle(prominent ? Color.black : .primary)
                .lineLimit(1)
                .padding(.horizontal, DS.Space.m)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(prominent ? Color.white.opacity(isHovered ? 0.85 : 1) : Color.primary.opacity(isHovered ? 0.12 : 0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}

/// A small line at the foot of a tool's details.
struct ToolNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(DS.Typography.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Details for "Giữ máy thức".
struct KeepAwakeView: View {
    let keepAwake: KeepAwake

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: "Giữ máy thức", subtitle: "Màn hình không tắt, máy không ngủ trong lúc build hay chạy model.")
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let until = keepAwake.until, until > context.date {
                    ToolStateCard(symbol: "cup.and.saucer.fill",
                                  title: "Còn \(RelativeTime.shortDuration(until.timeIntervalSince(context.date)))",
                                  detail: "Tới \(until.formatted(date: .omitted, time: .shortened))", isOn: true) {
                        ToolChoiceButton(title: "Tắt") { keepAwake.stop() }.fixedSize()
                    }
                } else {
                    ToolStateCard(symbol: "cup.and.saucer", title: "Đang tắt", detail: "Máy ngủ theo cài đặt của macOS", isOn: false) {}
                }
            }
            ToolChoices(title: "Giữ thức trong", options: KeepAwake.choices.map { (String($0.minutes), $0.title) }) {
                keepAwake.start(minutes: Int($0) ?? 60)
            }
            ToolNote("Dùng lệnh caffeinate của macOS: tắt MyNotch thì máy vẫn thức tới hết giờ đã chọn.")
        }
    }
}

/// Details for "Lấy mã màu".
struct ColorPickerView: View {
    let picker: ColorPickerTool
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: "Lấy mã màu", subtitle: "Chọn một điểm bất kỳ trên màn hình; mã HEX được chép ngay.")
            ToolStateCard(symbol: "eyedropper", title: "Kính lúp màu", detail: "Esc để huỷ", isOn: false) {
                ToolChoiceButton(title: "Chọn màu", prominent: true) { picker.pick() }.fixedSize()
            }
            if !picker.recent.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    GroupLabel(title: "Vừa lấy · bấm mã để chép")
                    ForEach(Array(picker.recent.enumerated()), id: \.offset) { _, color in
                        HStack(spacing: DS.Space.m) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: color)).frame(width: 22, height: 22)
                            ForEach(ClipText.colorFormats(color), id: \.self) { format in
                                Button(format) { copy(format) }.buttonStyle(.plain).font(DS.Typography.monoSmall)
                                    .clickableCursor().help("Chép \(format)")
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
    }
}

/// Details for "Hẹn giờ".
struct TimerView: View {
    let timer: TimerTool
    @State private var minutes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: "Hẹn giờ", subtitle: "Đếm ngược có chuông khi hết giờ, hoặc bấm giờ tới phần trăm giây.")
            TimelineView(.periodic(from: .now, by: timer.isRunning && timer.mode == .stopwatch ? 0.05 : 0.5)) { context in
                ToolStateCard(symbol: timer.mode == .stopwatch ? "stopwatch" : "timer",
                              title: timer.isActive ? TimerTool.format(timer.shown(at: context.date), hundredths: timer.mode == .stopwatch) : "Chưa chạy",
                              detail: timer.isActive ? (timer.isRunning ? timer.label : "\(timer.label) · đang dừng") : "Chọn thời gian bên dưới",
                              isOn: timer.isRunning) {
                    if timer.isActive {
                        HStack(spacing: DS.Space.xs) {
                            ToolChoiceButton(title: timer.isRunning ? "Dừng" : "Tiếp") {
                                timer.isRunning ? timer.pause() : timer.resume()
                            }.fixedSize()
                            ToolChoiceButton(title: "Huỷ") { timer.reset() }.fixedSize()
                        }
                    }
                }
            }
            ToolChoices(title: "Đếm ngược", options: TimerTool.presets.map { (String($0.minutes), $0.title) }) { id in
                let preset = TimerTool.presets.first { String($0.minutes) == id }
                timer.startCountdown(minutes: preset?.minutes ?? 5, label: preset?.title ?? "Hẹn giờ")
            }
            HStack(spacing: DS.Space.s) {
                TextField("Số phút khác", text: $minutes)
                    .textFieldStyle(.plain).font(DS.Typography.body)
                    .padding(.horizontal, DS.Space.s + 2).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.Palette.hover))
                    .onSubmit(startCustom)
                ToolChoiceButton(title: "Bắt đầu", action: startCustom).fixedSize()
                ToolChoiceButton(title: "Bấm giờ") { timer.startStopwatch() }.fixedSize()
            }
            ToolNote("Đang chạy thì cánh trái tai thỏ hiện giờ còn lại; hết giờ có chuông và thông báo.")
        }
    }

    private func startCustom() {
        guard let value = Double(minutes.replacingOccurrences(of: ",", with: ".")), value > 0 else { return }
        timer.startCountdown(minutes: value, label: "\(minutes) phút")
        minutes = ""
    }
}

/// Details for "Khoá bàn phím".
struct KeyboardLockView: View {
    let lock: KeyboardLock
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: "Khoá bàn phím", subtitle: "Bỏ qua mọi phím trong lúc lau bàn phím; chuột vẫn dùng được.")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let until = lock.until {
                    ToolStateCard(symbol: "keyboard.badge.ellipsis", title: "Còn \(TimerTool.format(max(0, until.timeIntervalSince(context.date))))",
                                  detail: "Bàn phím đang bị khoá", isOn: true) {
                        ToolChoiceButton(title: "Mở khoá", prominent: true) { lock.unlock() }.fixedSize()
                    }
                } else {
                    ToolStateCard(symbol: "keyboard", title: "Bàn phím đang dùng được", detail: denied ? "Cần quyền Trợ năng" : nil, isOn: false) {}
                }
            }
            ToolChoices(title: "Khoá trong", options: [("30", "30 giây"), ("60", "1 phút"), ("120", "2 phút")]) {
                denied = !lock.lock(seconds: TimeInterval($0) ?? 120)
            }
            ToolNote("Tự mở khi hết giờ. Muốn mở sớm thì dùng chuột bấm Mở khoá.")
        }
    }
}
