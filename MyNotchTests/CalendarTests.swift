import Foundation
import Defaults
import Testing
import UserNotifications
@testable import MyNotch

struct CalendarTests {
    @Test func vegetarianDaysFollowLunarDateIncludingLeapMonths() {
        for leap in [false, true] {
            for day in 1...30 {
                let lunar = VietnameseLunarDate(day: day, month: 2, year: 2023, isLeapMonth: leap)
                #expect(lunar.isVegetarianDay == (day == 1 || day == 15))
            }
        }
        #expect(VietnameseLunarDate.convert(day: 9, month: 11, year: 2026).isVegetarianDay)
        #expect(VietnameseLunarDate.convert(day: 23, month: 11, year: 2026).isVegetarianDay)
        #expect(!VietnameseLunarDate.convert(day: 19, month: 11, year: 2026).isVegetarianDay)
    }

    @Test(arguments: [
        (2026, 2, 17, 1, 1, 2026, false),
        (2025, 1, 29, 1, 1, 2025, false),
        (2023, 3, 22, 1, 2, 2023, true),
        (2023, 4, 20, 1, 3, 2023, false),
        (2030, 2, 2, 1, 1, 2030, false),
        (2007, 2, 17, 1, 1, 2007, false),
        (1985, 1, 21, 1, 1, 1985, false),
        (2026, 2, 16, 29, 12, 2025, false)
    ])
    func vietnameseDates(_ fixture: (Int, Int, Int, Int, Int, Int, Bool)) {
        let (year, month, day, lunarDay, lunarMonth, lunarYear, leap) = fixture
        #expect(VietnameseLunarDate.convert(day: day, month: month, year: year)
            == VietnameseLunarDate(day: lunarDay, month: lunarMonth, year: lunarYear, isLeapMonth: leap))
    }

    @Test func monthGridHandlesSixWeeksLeapYearAndYearBoundary() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        for (year, month, count) in [(2026, 11, 30), (2024, 2, 29), (2026, 12, 31)] {
            let date = calendar.date(from: DateComponents(year: year, month: month, day: 19))!
            let grid = CalendarMonth(date: date, timeZone: calendar.timeZone)
            #expect(grid.days.count == 42)
            #expect(grid.days.filter(\.isInMonth).count == count)
            #expect(calendar.component(.weekday, from: grid.days[0].date) == 2)
            #expect(Set(grid.days.map(\.date)).count == 42)
            #expect(grid.days.allSatisfy { (1...30).contains($0.lunar.day) && (1...12).contains($0.lunar.month) })
        }
    }
}

struct CalendarReminderTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return calendar
    }

    @Test func combinesSelectedDayWithTimeAndPersistsCompletion() throws {
        let day = calendar.date(from: DateComponents(year: 2030, month: 2, day: 2))!
        let time = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 9, minute: 15))!
        var item = try CalendarReminder.make(text: "  Gọi gia đình  ", day: day, time: time, now: .distantPast, calendar: calendar)
        #expect(item.text == "Gọi gia đình")
        #expect(item.notificationScheduled == false)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            == DateComponents(year: 2030, month: 2, day: 2, hour: 9, minute: 15))
        item.isDone = true
        let suiteName = "MyNotchCalendarTests-\(UUID().uuidString)"
        let suite = try #require(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        let key = Defaults.Key<[CalendarReminder]>("reminders", default: [], suite: suite)
        Defaults[key] = [item]
        #expect(Defaults[key] == [item])
        #expect(Defaults[key][0].notificationID == item.notificationID)
    }

    @Test func pendingNotificationsSurviveSaveAndSkipCompletedPastOrLegacyItems() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var item = CalendarReminder(text: "Nghỉ lễ", date: now.addingTimeInterval(3600), notificationScheduled: false)
        let saved = try JSONDecoder().decode(CalendarReminder.self, from: JSONEncoder().encode(item))
        #expect(saved.needsScheduling(at: now))
        #expect(!saved.needsScheduling(at: now.addingTimeInterval(3600)))
        item.isDone = true
        #expect(!item.needsScheduling(at: now))
        item.isDone = false
        item.notificationScheduled = true
        #expect(!item.needsScheduling(at: now))
        item.notificationScheduled = nil
        let legacy = try JSONDecoder().decode(CalendarReminder.self, from: JSONEncoder().encode(item))
        #expect(legacy.notificationScheduled == nil)
        #expect(!legacy.needsScheduling(at: now))
    }

    @Test func mapsThrownSystemPermissionErrorAndPreservesTypedErrors() {
        let systemError = NSError(domain: UNErrorDomain, code: UNError.Code.notificationsNotAllowed.rawValue)
        #expect(Notifier.reminderError(systemError) as? Notifier.SchedulingError == .permissionDenied)
        #expect(Notifier.reminderError(Notifier.SchedulingError.permissionDenied) as? Notifier.SchedulingError == .permissionDenied)
        let unrelated = NSError(domain: "test", code: 99)
        let mapped = Notifier.reminderError(unrelated) as NSError
        #expect(mapped.domain == "test" && mapped.code == 99)
    }

    @Test func rejectsEmptyAndPastReminders() {
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19))!
        let time = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 9))!
        #expect(throws: CalendarReminder.ValidationError.emptyText) {
            try CalendarReminder.make(text: " \n ", day: day, time: time, now: .distantPast, calendar: calendar)
        }
        #expect(throws: CalendarReminder.ValidationError.pastDate) {
            try CalendarReminder.make(text: "Gọi gia đình", day: day, time: time, now: time, calendar: calendar)
        }
    }

    @Test func rejectsMissingTimeDuringDaylightSavingTransition() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let time = calendar.date(from: DateComponents(year: 2026, month: 1, day: 8, hour: 2, minute: 30))!
        #expect(throws: CalendarReminder.ValidationError.invalidTime) {
            try CalendarReminder.make(text: "Nhắc việc", day: day, time: time, now: .distantPast, calendar: calendar)
        }
    }
}
