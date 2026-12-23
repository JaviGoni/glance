import Foundation

/// Readings of each account's weekly limit, kept on disk for a month, to draw the daily charts.
/// A day's usage is how much the weekly % rose during it; after a weekly reset the new value counts as-is.
@MainActor
final class WeekHistory {
    private struct Sample: Codable {
        var t: Double // seconds since 1970
        var used: Double
    }

    private var samples: [String: [Sample]] = [:]
    private let url: URL

    /// `url` is where readings are saved; tests pass a temporary file.
    init(url: URL = Support.privateFile("week-history.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String: [Sample]].self, from: data) {
            samples = saved
        }
    }

    func record(accountID: UUID, weekUsed: Double) {
        let key = accountID.uuidString
        let now = Date().timeIntervalSince1970
        var list = samples[key] ?? []
        // Unchanged readings add nothing; keep one every 15 min so a day without use still shows up.
        if let last = list.last, last.used == weekUsed, now - last.t < 900 { return }
        list.append(Sample(t: now, used: weekUsed))
        list.removeAll { now - $0.t > 31 * 86_400 } // a month, for the 30-day history in Estadísticas
        samples[key] = list
        // Accounts that are gone stop getting readings; forget them after the same month.
        samples = samples.filter { now - ($0.value.last?.t ?? 0) <= 31 * 86_400 }
        if let data = try? JSONEncoder().encode(samples) { try? Support.writePrivate(data, to: url) }
    }

    /// Usage rebuilt from the CLIs' logs (see `Backfill`); recomputed on refresh, not saved.
    private var estimates: [String: [UsageEvent]] = [:]

    func setEstimates(accountID: UUID, events: [UsageEvent]) {
        estimates[accountID.uuidString] = events
    }

    /// % of the weekly limit used on each of the last 7 days, oldest first, today last.
    func lastSevenDays(accountID: UUID) -> [(day: Date, used: Double, estimated: Bool)] {
        lastDays(7, accountID: accountID)
    }

    /// Last 7 days against the 7 before them, in % of the weekly limit.
    func weekComparison(accountID: UUID) -> (current: Double, previous: Double, estimated: Bool) {
        let days = lastDays(14, accountID: accountID)
        let previous = days.prefix(7), current = days.suffix(7)
        return (current.reduce(0) { $0 + $1.used }, previous.reduce(0) { $0 + $1.used }, days.contains { $0.estimated })
    }

    /// % of the weekly limit used on each of the last `count` days, oldest first, today last.
    /// Glance's own readings win; log-based estimates fill in only what happened before the first one.
    func lastDays(_ count: Int, accountID: UUID) -> [(day: Date, used: Double, estimated: Bool)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var totals = [Date: Double]()
        var estimatedDays = Set<Date>()

        let list = samples[accountID.uuidString] ?? []
        for (previous, current) in zip(list, list.dropFirst()) {
            let delta = current.used >= previous.used ? current.used - previous.used : current.used
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: current.t))
            totals[day, default: 0] += delta
        }
        let firstReading = list.first?.t ?? Date().timeIntervalSince1970
        for event in estimates[accountID.uuidString] ?? [] where event.t < firstReading {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: event.t))
            totals[day, default: 0] += event.percent
            estimatedDays.insert(day)
        }
        return days.map { ($0, totals[$0] ?? 0, estimatedDays.contains($0)) }
    }
}
