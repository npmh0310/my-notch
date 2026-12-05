import SwiftUI
import Defaults

struct CalendarMonth {
    struct Day: Identifiable {
        let date: Date
        let number: Int
        let isInMonth: Bool
        let lunar: VietnameseLunarDate
        var id: Date { date }
    }

    let start: Date
    let days: [Day]
    let calendar: Calendar

    init(date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        let start = calendar.dateInterval(of: .month, for: date)!.start
        self.start = start
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start)!
        days = (0..<42).map { index in
            let date = calendar.date(byAdding: .day, value: index, to: first)!
            let parts = calendar.dateComponents([.day, .month, .year], from: date)
            return Day(date: date, number: parts.day!,
                       isInMonth: calendar.isDate(date, equalTo: start, toGranularity: .month),
                       lunar: .convert(day: parts.day!, month: parts.month!, year: parts.year!))
        }
    }

    var title: String { "Tháng \(calendar.component(.month, from: start)) · \(calendar.component(.year, from: start))" }
}

/// The month's lunar dates stay cached while selecting days; no polling or network.
struct CalendarCard: View {
    private let initialDate: Date
    @State private var month: CalendarMonth?
    @State private var selection: Date
    @Default private var reminders: [CalendarReminder]
    @State private var draft = ""
    @State private var reminderTime = Date.now.addingTimeInterval(3600)
    @State private var saving = false
    @State private var problem: String?
    @State private var permissionDenied = false

    init(date: Date = .now, remindersKey: Defaults.Key<[CalendarReminder]> = .calendarReminders) {
        _reminders = Default(remindersKey)
        initialDate = date
        _selection = State(initialValue: date)
    }

    var body: some View {
        HStack(spacing: 0) {
            if let month {
                monthGrid(month).padding(DS.Space.l)
                Rectangle().fill(DS.Palette.divider).frame(width: 1)
                selectedDay(month)
                    .padding(DS.Space.l)
                    .frame(width: DS.Calendar.detailWidth)
                    .frame(maxHeight: .infinity)
                    .background(DS.Palette.hover)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.primary)
        .background(NotchLayout.Ink.surface)
        .clipShape(RoundedRectangle(cornerRadius: NotchLayout.cardRadius))
        .environment(\.colorScheme, .dark)
        .onAppear { if month == nil { show(initialDate) } }
        .task { await retryIfAllowed() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await retryIfAllowed() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in show(.now) }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in show(selection) }
    }

    private func selectedDay(_ month: CalendarMonth) -> some View {
        let items = reminders.filter { month.calendar.isDate($0.date, inSameDayAs: selection) }
            .sorted { $0.isDone == $1.isDone ? $0.date < $1.date : !$0.isDone }
        return VStack(alignment: .leading, spacing: DS.Space.m) {
            if let day = month.days.first(where: { month.calendar.isDate($0.date, inSameDayAs: selection) }) {
                HStack(alignment: .center, spacing: DS.Space.m) {
                    Text("\(day.number)").font(DS.Typography.calendarDay)
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(day.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "vi_VN"))))
                            .font(DS.Typography.bodyMedium)
                        Text(day.date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "vi_VN"))))
                            .font(DS.Typography.caption).foregroundStyle(NotchLayout.Ink.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                Label("\(day.lunar.day)/\(day.lunar.month) âm\(day.lunar.isLeapMonth ? " · nhuận" : "")", systemImage: "moon")
                    .font(DS.Typography.caption).foregroundStyle(DS.Palette.success)
                if day.lunar.isVegetarianDay {
                    Label(day.lunar.day == 1 ? "Ăn chay · Mùng 1" : "Ăn chay · Rằm", systemImage: "leaf.fill")
                        .font(DS.Typography.badge).foregroundStyle(DS.Palette.success)
                        .padding(.horizontal, DS.Space.s).padding(.vertical, DS.Space.xs)
                        .background(Capsule().fill(DS.Palette.success.opacity(0.12)))
                }
            }
            Divider()
            HStack {
                Text("Nhắc việc").font(DS.Typography.title)
                Spacer()
                Text("\(items.filter { !$0.isDone }.count)").font(DS.Typography.badge).foregroundStyle(NotchLayout.Ink.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if items.isEmpty {
                        Label("Chưa có nhắc việc", systemImage: "bell")
                            .font(DS.Typography.body).foregroundStyle(NotchLayout.Ink.muted)
                            .padding(.top, DS.Space.s)
                    }
                    ForEach(items) { item in reminderRow(item) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            reminderComposer
        }
    }

    private func reminderRow(_ item: CalendarReminder) -> some View {
        HStack(alignment: .top, spacing: DS.Space.xs) {
            Button {
                guard let index = reminders.firstIndex(where: { $0.id == item.id }) else { return }
                reminders[index].isDone = true
                Notifier.cancel(id: item.notificationID)
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.isDone ? DS.Palette.success : NotchLayout.Ink.muted)
                    .frame(width: DS.Space.xl, height: DS.Space.xl)
            }
            .buttonStyle(.plain).clickableCursor().disabled(item.isDone)
            .accessibilityLabel(item.isDone ? "Đã hoàn thành" : "Hoàn thành nhắc việc")
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(item.text).font(DS.Typography.body).strikethrough(item.isDone).lineLimit(2)
                    .foregroundStyle(item.isDone ? NotchLayout.Ink.muted : Color.primary)
                Text(item.date, style: .time).font(DS.Typography.caption).foregroundStyle(NotchLayout.Ink.muted)
                if item.notificationScheduled == false && !item.isDone {
                    Label("Chưa đặt thông báo", systemImage: "bell.slash")
                        .font(DS.Typography.badge).foregroundStyle(DS.Palette.warning)
                }
            }
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", help: "Xoá nhắc việc", tint: DS.Palette.danger) {
                reminders.removeAll { $0.id == item.id }
                Notifier.cancel(id: item.notificationID)
            }
            .accessibilityLabel("Xoá \(item.text)")
        }
        .padding(.vertical, DS.Space.xs)
    }

    private var reminderComposer: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if let problem {
                Text(problem).font(DS.Typography.badge).foregroundStyle(DS.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if permissionDenied {
                    Button("Mở Cài đặt thông báo") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .font(DS.Typography.caption).buttonStyle(.plain).clickableCursor()
                } else {
                    Button("Thử lại thông báo") { Task { await retryNotifications() } }
                        .font(DS.Typography.caption).buttonStyle(.plain).clickableCursor()
                }
            }
            Text("Nội dung nhắc việc").font(DS.Typography.caption).foregroundStyle(NotchLayout.Ink.muted)
            TextField("Nhập việc cần nhắc…", text: $draft)
                .textFieldStyle(.plain).font(DS.Typography.body)
                .padding(DS.Space.s)
                .background(RoundedRectangle(cornerRadius: DS.Radius.row).fill(DS.Palette.hover))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.row).strokeBorder(DS.Palette.divider, lineWidth: 1))
                .onSubmit { addReminder() }
                .accessibilityLabel("Nội dung nhắc việc")
            HStack {
                Text("Giờ nhắc").font(DS.Typography.caption).foregroundStyle(NotchLayout.Ink.muted)
                Spacer(minLength: DS.Space.xs)
                DatePicker("Giờ nhắc", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field).fixedSize()
                    .accessibilityLabel("Giờ nhắc")
            }
            Button(action: addReminder) {
                Label(saving ? "Đang lưu…" : "Thêm nhắc việc", systemImage: "plus")
                    .font(DS.Typography.bodyMedium).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.regular).tint(DS.Calendar.selected).clickableCursor()
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
        }
        .disabled(saving)
    }

    private func addReminder() {
        guard !saving else { return }
        do {
            let item = try CalendarReminder.make(text: draft, day: selection, time: reminderTime)
            reminders.append(item)
            draft = ""
            Task { await retryNotifications() }
        } catch { problem = error.localizedDescription }
    }

    private func retryIfAllowed() async {
        guard !saving, reminders.contains(where: { $0.needsScheduling() }) else { return }
        let allowed = await Notifier.notificationsAllowed()
        guard !saving else { return }
        if allowed {
            await retryNotifications()
        } else {
            showNotificationError(Notifier.SchedulingError.permissionDenied)
        }
    }

    private func retryNotifications() async {
        guard !saving else { return }
        let pending = reminders.filter { $0.needsScheduling() }
        guard !pending.isEmpty else { return }
        saving = true
        problem = nil
        permissionDenied = false
        defer { saving = false }
        for item in pending {
            guard reminders.contains(where: { $0.id == item.id && !$0.isDone }) else { continue }
            do {
                try await Notifier.scheduleReminder(id: item.notificationID, at: item.date, body: item.text)
                if let index = reminders.firstIndex(where: { $0.id == item.id && !$0.isDone }) {
                    reminders[index].notificationScheduled = true
                } else {
                    Notifier.cancel(id: item.notificationID)
                }
            } catch {
                showNotificationError(error)
                break
            }
        }
    }

    private func showNotificationError(_ error: Error) {
        permissionDenied = (error as? Notifier.SchedulingError) == .permissionDenied
        problem = permissionDenied
            ? "Đã lưu nhắc việc. Bật thông báo cho MyNotch để được nhắc đúng giờ."
            : "Đã lưu nhắc việc nhưng chưa đặt được thông báo. Bạn có thể thử lại."
    }

    private func monthGrid(_ month: CalendarMonth) -> some View {
        let markedDays = Set(reminders.filter { !$0.isDone }.map { month.calendar.startOfDay(for: $0.date) })
        return VStack(spacing: DS.Space.m) {
            HStack(spacing: DS.Space.xs) {
                Text(month.title).font(DS.Typography.title).layoutPriority(1)
                Spacer(minLength: DS.Space.xs)
                IconButton(symbol: "chevron.left", help: "Tháng trước") { move(-1) }
                    .accessibilityLabel("Tháng trước")
                Button("Hôm nay") { show(.now) }
                    .buttonStyle(.bordered).controlSize(.small).font(DS.Typography.caption).clickableCursor()
                IconButton(symbol: "chevron.right", help: "Tháng sau") { move(1) }
                    .accessibilityLabel("Tháng sau")
            }
            Grid(horizontalSpacing: DS.Space.xs, verticalSpacing: DS.Space.xs) {
                GridRow {
                    ForEach(["T2", "T3", "T4", "T5", "T6", "T7", "CN"], id: \.self) { day in
                        Text(day).font(DS.Typography.caption)
                            .foregroundStyle(day == "CN" ? DS.Palette.danger : NotchLayout.Ink.muted)
                            .frame(maxWidth: .infinity).padding(.bottom, DS.Space.s)
                    }
                }
                ForEach(0..<6, id: \.self) { week in
                    GridRow {
                        ForEach(month.days[(week * 7)..<(week * 7 + 7)]) { day in
                            CalendarDayButton(day: day,
                                              selected: month.calendar.isDate(day.date, inSameDayAs: selection),
                                              today: month.calendar.isDateInToday(day.date),
                                              hasReminder: markedDays.contains(day.date)) {
                                if day.isInMonth { selection = day.date } else { show(day.date) }
                                problem = nil
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: DS.Space.xs) {
                RoundedRectangle(cornerRadius: DS.Space.xxs)
                    .strokeBorder(DS.Palette.success, lineWidth: 1)
                    .frame(width: DS.Space.s, height: DS.Space.s)
                Text("Hôm nay")
                Circle().fill(DS.Palette.warning).frame(width: DS.Size.bar, height: DS.Size.bar)
                    .padding(.leading, DS.Space.xs)
                Text("Nhắc việc")
                Label("Ăn chay", systemImage: "leaf.fill")
                    .foregroundStyle(DS.Palette.success).padding(.leading, DS.Space.xs)
                    .help("Mùng 1 và ngày rằm âm lịch")
                Spacer(minLength: DS.Space.xs)
                Text("Dương / Âm")
            }
            .font(DS.Typography.badge).foregroundStyle(NotchLayout.Ink.muted)
        }
    }

    private func move(_ offset: Int) {
        guard let month, let date = month.calendar.date(byAdding: .month, value: offset, to: month.start) else { return }
        show(date)
    }

    private func show(_ date: Date) {
        month = CalendarMonth(date: date)
        selection = date
    }
}

private struct CalendarDayButton: View {
    let day: CalendarMonth.Day
    let selected: Bool
    let today: Bool
    let hasReminder: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: DS.Space.xxs) {
                Text("\(day.number)").font(DS.Calendar.number)
                    .foregroundStyle(selected ? DS.Calendar.selectedInk : day.isInMonth ? Color.primary : NotchLayout.Ink.muted)
                Text(day.lunar.shortLabel).font(DS.Typography.caption)
                    .foregroundStyle(selected ? DS.Calendar.selectedInk.opacity(0.8) : day.lunar.isVegetarianDay ? DS.Palette.success : NotchLayout.Ink.muted)
            }
            .padding(.bottom, DS.Space.xs)
            .frame(maxWidth: .infinity, minHeight: DS.Space.xl * 2 + DS.Space.xs)
            .background(RoundedRectangle(cornerRadius: DS.Radius.row)
                .fill(selected ? DS.Calendar.selected : hovered ? DS.Palette.hover : day.lunar.isVegetarianDay ? DS.Palette.success.opacity(0.10) : .clear))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.row)
                .strokeBorder(today ? DS.Palette.success : .clear, lineWidth: 2))
            .overlay(alignment: .topTrailing) {
                if day.lunar.isVegetarianDay {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: DS.text(9), weight: .medium))
                        .foregroundStyle(selected ? DS.Calendar.selectedInk : DS.Palette.success)
                        .padding(.top, DS.Space.xs).padding(.trailing, DS.Space.xxs)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if hasReminder {
                    Circle().fill(selected ? DS.Calendar.selectedInk : DS.Palette.warning)
                        .frame(width: DS.Space.xs, height: DS.Space.xs)
                        .padding(.bottom, DS.Space.xxs)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).clickableCursor()
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .accessibilityLabel("\(day.date.formatted(.dateTime.day().month().year().locale(Locale(identifier: "vi_VN")))), âm lịch \(day.lunar.label)\(today ? ", hôm nay" : "")\(hasReminder ? ", có nhắc việc" : "")\(day.lunar.isVegetarianDay ? ", ngày ăn chay" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
