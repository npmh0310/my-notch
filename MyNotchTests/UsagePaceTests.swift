import Foundation
import Testing
@testable import MyNotch

@Suite struct UsagePaceTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var resetsAt: Date { now + 3 * 3600 }

    private func sample(_ minutesAgo: Double, _ used: Double, reset: Date? = nil) -> UsageSample {
        UsageSample(date: now - minutesAgo * 60, used: used, resetsAt: reset ?? resetsAt)
    }

    @Test func runsOutBeforeReset() throws {
        // 20% per 30 min, at 60% now: full in 60 min, reset in 3 h.
        let window = UsageWindow(title: "Session", used: 0.6, resetsAt: resetsAt)
        let pace = UsageHistory.pace(samples: [sample(30, 0.4), sample(0, 0.6)], window: window, resetsAt: resetsAt, now: now)
        guard case .runsOut(let at, let before) = pace else { Issue.record("expected runsOut, got \(String(describing: pace))"); return }
        #expect(abs(at.timeIntervalSince(now + 3600)) < 1)
        #expect(abs(before - 2 * 3600) < 1)
    }

    @Test func onTrackProjectsUsageAtReset() {
        // 3% per hour, 10% now, 3 h left: ~19% at reset.
        let window = UsageWindow(title: "Session", used: 0.10, resetsAt: resetsAt)
        let pace = UsageHistory.pace(samples: [sample(60, 0.07), sample(0, 0.10)], window: window, resetsAt: resetsAt, now: now)
        guard case .onTrack(let projected) = pace else { Issue.record("expected onTrack"); return }
        #expect(abs(projected - 0.19) < 0.001)
    }

    @Test func ignoresSamplesFromPreviousWindow() {
        let window = UsageWindow(title: "Session", used: 0.2, resetsAt: resetsAt)
        let old = sample(60, 0.9, reset: now - 600) // last window
        #expect(UsageHistory.pace(samples: [old, sample(0, 0.2)], window: window, resetsAt: resetsAt, now: now) == nil)
    }

    @Test func needsTenMinutesOfHistory() {
        let window = UsageWindow(title: "Session", used: 0.3, resetsAt: resetsAt)
        #expect(UsageHistory.pace(samples: [sample(5, 0.2), sample(0, 0.3)], window: window, resetsAt: resetsAt, now: now) == nil)
    }

    @Test func idleAccountStaysWhereItIs() {
        let window = UsageWindow(title: "Weekly", used: 0.5, resetsAt: resetsAt)
        let pace = UsageHistory.pace(samples: [sample(120, 0.5), sample(0, 0.5)], window: window, resetsAt: resetsAt, now: now)
        #expect(pace == .onTrack(projected: 0.5))
    }

    @Test func toleratesResetTimeDrift() {
        // The API reports 05:59:59.8 one time and 06:00:00.4 the next for the same window.
        let window = UsageWindow(title: "Session", used: 0.5, resetsAt: resetsAt)
        let samples = [sample(30, 0.4, reset: resetsAt - 0.6), sample(0, 0.5)]
        #expect(UsageHistory.pace(samples: samples, window: window, resetsAt: resetsAt, now: now) != nil)
    }
}

@Suite struct ShortLabelTests {
    @Test func usesFirstLetterUnlessItCollides() {
        #expect(AppState.shortLabels(["side", "personal", "Codex"]) == ["S", "P", "C"])
        #expect(AppState.shortLabels(["work", "web", "Codex"]) == ["Wo", "We", "C"])
    }
}

@Suite struct WingItemTests {
    private func item(_ label: String, _ weekly: Double) -> MenuBarUsage {
        MenuBarUsage(label: label, windows: [0.5, weekly], level: .normal, isStale: false, weekly: weekly)
    }

    @Test func threeMostRecentThenHidesWeeklyOverNinety() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let items = [item("A", 0.95), item("B", 0.2), item("C", 0.5), item("D", 0.1), item("E", 0.3), item("F", 0.89)]
        let lastUsed: [Date?] = [t, t - 60, nil, t - 10, nil, t - 30]
        // Top three by recency: A, D, F. A is over 90% weekly, so only two show; B doesn't fill in.
        #expect(AppState.wingItems(items, lastUsed: lastUsed).map(\.label) == ["D", "F"])
        #expect(AppState.wingItems(items, lastUsed: [nil, nil, nil, nil, nil, nil]).isEmpty)
    }

    @Test func lastIncreaseIgnoresFlatAndResetReadings() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let samples = [0.1, 0.3, 0.3, 0.0, 0.0].enumerated().map {
            UsageSample(date: t + Double($0.offset) * 60, used: $0.element, resetsAt: nil)
        }
        #expect(UsageHistory.lastIncrease(samples) == t + 60)
        #expect(UsageHistory.lastIncrease([]) == nil)
    }
}
