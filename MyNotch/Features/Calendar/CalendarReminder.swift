import Defaults
import Foundation

nonisolated struct CalendarReminder: Codable, Hashable, Identifiable, Sendable, Defaults.Serializable {
    var id = UUID()
    let text: String
    let date: Date
    var isDone = false
    // Missing on older records, which were only saved after successful scheduling.
    var notificationScheduled: Bool?

    func needsScheduling(at now: Date = .now) -> Bool {
        notificationScheduled == false && !isDone && date.timeIntervalSince(now) > 1
    }

    var notificationID: String { "mynotch.calendar.\(id.uuidString)" }

    enum ValidationError: LocalizedError, Equatable {
        case emptyText, invalidTime, pastDate
        var errorDescription: String? {
            switch self {
            case .emptyText: "Nhập nội dung cần nhắc."
            case .invalidTime: "Giờ này không tồn tại trong ngày đã chọn."
            case .pastDate: "Chọn ngày và giờ trong tương lai."
            }
        }
    }

    static func make(text: String, day: Date, time: Date, now: Date = .now, calendar: Calendar = .current) throws -> Self {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ValidationError.emptyText }
        let hour = calendar.component(.hour, from: time)
        let minute = calendar.component(.minute, from: time)
        guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .strict),
              calendar.isDate(date, inSameDayAs: day),
              calendar.component(.hour, from: date) == hour,
              calendar.component(.minute, from: date) == minute else { throw ValidationError.invalidTime }
        guard date.timeIntervalSince(now) > 1 else { throw ValidationError.pastDate }
        return Self(text: text, date: date, notificationScheduled: false)
    }
}

extension Defaults.Keys {
    static let calendarReminders = Key<[CalendarReminder]>("calendarReminders", default: [])
}
