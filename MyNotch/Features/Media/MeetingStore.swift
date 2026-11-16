import AppKit
import EventKit
import Observation

/// The next meeting from Calendar (every account added there: iCloud, Google, Exchange/Teams).
@Observable
final class MeetingStore {
    struct Meeting: Equatable {
        var title: String
        var start: Date
        var end: Date
        var joinURL: URL?
        var calendarColor: NSColor?
    }

    enum Access { case unknown, granted, denied }

    /// Meetings still to come or running in the next 24 hours, soonest first.
    private(set) var upcoming: [Meeting] = []
    private(set) var access: Access = .unknown

    var next: Meeting? { upcoming.first }

    /// As many rows as the Music tab's calendar card holds.
    static let listLimit = 5

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observer: NSObjectProtocol?

    func start() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = .granted
            begin()
        case .notDetermined:
            Task {
                let granted = (try? await store.requestFullAccessToEvents()) ?? false
                access = granted ? .granted : .denied
                if granted { begin() }
            }
        default:
            access = .denied
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func join(_ meeting: Meeting) {
        guard let url = meeting.joinURL else { return }
        NSWorkspace.shared.open(Self.preferredAppURL(url))
    }

    func openCalendar() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    private func begin() {
        refresh()
        // A minute is enough for "in 5 min"; the view ticks the countdown itself.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard access == .granted else { return }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 3600), calendars: nil)
        let meetings = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now && !Self.declined($0) }
            .sorted { $0.startDate < $1.startDate }
            .prefix(Self.listLimit)
            .map {
                Meeting(title: $0.title ?? "Sự kiện", start: $0.startDate, end: $0.endDate,
                        joinURL: Self.joinURL(url: $0.url, location: $0.location, notes: $0.notes),
                        calendarColor: $0.calendar?.color)
            }
        if meetings != upcoming { upcoming = Array(meetings) }
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
    }

    // MARK: - Links

    /// Hosts of video calls, most specific first.
    nonisolated static let meetingHosts = ["teams.microsoft.com", "teams.live.com", "meet.google.com", "zoom.us",
                                           "webex.com", "app.slack.com", "facetime.apple.com"]

    /// The call link of an event: the URL field, then location, then notes. Prefers a
    /// known video-call host; nil when the event has no such link.
    nonisolated static func joinURL(url: URL?, location: String?, notes: String?) -> URL? {
        var candidates: [URL] = []
        if let url { candidates.append(url) }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for text in [location, notes].compactMap({ $0 }) {
                let range = NSRange(text.startIndex..., in: text)
                candidates += detector.matches(in: text, range: range).compactMap(\.url)
            }
        }
        return candidates.first { url in
            guard let host = url.host?.lowercased() else { return false }
            return meetingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    /// Teams links open the desktop app directly when it's installed, instead of a browser tab.
    static func preferredAppURL(_ url: URL) -> URL {
        let teamsInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams2") != nil
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams") != nil
        return teamsInstalled ? teamsAppURL(url) : url
    }

    /// `https://teams.microsoft.com/l/meetup-join/…` → `msteams:/l/meetup-join/…`. Other links unchanged.
    nonisolated static func teamsAppURL(_ url: URL) -> URL {
        guard url.host?.lowercased() == "teams.microsoft.com",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = "msteams"
        components.host = nil
        return components.url ?? url
    }
}
