import Foundation
import Testing
@testable import Glance

/// Pace forecast, thresholds and the 7-day history.
struct ForecastTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(used: Double, resetsIn: TimeInterval, length: TimeInterval = 18_000) -> UsageWindow {
        UsageWindow(id: UsageWindow.fiveHourID, label: UsageWindow.fiveHourLabel, usedPercent: used, resetsAt: now.addingTimeInterval(resetsIn), windowSeconds: length)
    }

    @Test func runsOutBeforeResetFromRecentPace() {
        // 10 % in the last 30 min → 50 % left lasts 2.5 h; the window resets in 3 h.
        let samples = [UsageSample(date: now.addingTimeInterval(-1800), used: 40, resetsAt: nil),
                       UsageSample(date: now, used: 50, resetsAt: nil)]
        let pace = Pace.forecast(window: window(used: 50, resetsIn: 3 * 3600), samples: samples, now: now)
        #expect(pace == .runsOut(now.addingTimeInterval(9000)))
    }

    @Test func lastsUntilReset() {
        let samples = [UsageSample(date: now.addingTimeInterval(-1800), used: 49, resetsAt: nil),
                       UsageSample(date: now, used: 50, resetsAt: nil)]
        #expect(Pace.forecast(window: window(used: 50, resetsIn: 3600), samples: samples, now: now) == .lasts)
    }

    @Test func averageSinceWindowStartWithoutHistory() {
        // 2 h into a 5 h window at 80 % → 40 %/h → 20 % left lasts 30 min, before the reset in 3 h.
        let pace = Pace.forecast(window: window(used: 80, resetsIn: 3 * 3600), samples: [], now: now)
        #expect(pace == .runsOut(now.addingTimeInterval(1800)))
    }

    @Test func noForecastWithoutUse() {
        #expect(Pace.forecast(window: window(used: 0.5, resetsIn: 3600), samples: [], now: now) == nil)
        var notStarted = window(used: 0, resetsIn: 18_000)
        notStarted.notStarted = true
        #expect(Pace.forecast(window: notStarted, samples: [], now: now) == nil)
    }

    @Test func stoppedUsingLasts() {
        let samples = [UsageSample(date: now.addingTimeInterval(-1800), used: 50, resetsAt: nil),
                       UsageSample(date: now, used: 50, resetsAt: nil)]
        #expect(Pace.forecast(window: window(used: 50, resetsIn: 3600), samples: samples, now: now) == .lasts)
    }

    /// Red is always below orange: at most half of it, in 5 % steps.
    @Test(arguments: [(50, 25), (25, 10), (20, 10), (15, 5), (10, 5)])
    func highestRedThreshold(orange: Int, red: Int) {
        #expect(Thresholds(orange: orange, red: 50).red == red)
    }

    @Test func thresholdsStayInRange() {
        var thresholds = Thresholds(orange: 35, red: 15) // every step of the slider is kept
        #expect(thresholds.orange == 35 && thresholds.red == 15)
        thresholds.orange = 20
        #expect(thresholds.red == 10) // pushed down with it
        #expect(Thresholds(orange: 5, red: 0) == Thresholds(orange: 10, red: 5))
        #expect([21.0, 20, 11, 10].map(thresholds.level) == [.normal, .warning, .warning, .critical])
    }

    @Test @MainActor func weekHistoryCountsDailyIncreases() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("glance-week-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let history = WeekHistory(url: url)
        let id = UUID()
        history.record(accountID: id, weekUsed: 10, resetsAt: nil)
        history.record(accountID: id, weekUsed: 15, resetsAt: nil)
        let days = history.lastSevenDays(accountID: id)
        #expect(days.count == 7)
        #expect(days.last?.used == 5) // today: from 10 % to 15 %
        #expect(days.dropLast().allSatisfy { $0.used == 0 })
    }
}
