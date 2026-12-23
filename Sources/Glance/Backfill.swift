import Foundation

/// A slice of weekly-limit usage (%) at a moment, rebuilt from the CLIs' own logs.
struct UsageEvent: Sendable, Equatable {
    var t: Double // seconds since 1970
    var percent: Double
}

/// Rebuilds past daily usage from local logs for the days before Glance was recording:
/// - Codex logs its weekly % over time, so its days are exact.
/// - Claude Code only logs tokens, so the current weekly % is spread over the window's messages by
///   an approximate cost weight; days are estimates.
/// Reads through `LogIndex`, so a refresh only parses what was appended to the logs.
enum Backfill {
    static func claude(dir: URL, week: UsageWindow?) async -> [UsageEvent] {
        guard let week, week.usedPercent > 0, let reset = week.resetsAt else { return [] }
        let index = LogIndex.shared
        await index.update([(.claude, dir)])
        let hours = await index.hourTokens(in: [dir], since: Date().addingTimeInterval(-LogIndex.horizon))
        return claudeEvents(hours, weekUsed: week.usedPercent, windowStart: reset.addingTimeInterval(-604_800))
    }

    static func codex(dir: URL) async -> [UsageEvent] {
        let index = LogIndex.shared
        await index.update([(.codex, dir)])
        let readings = await index.weeklyReadings(in: [dir], since: Date().addingTimeInterval(-LogIndex.horizon))
        return codexEvents(readings.map { ($0.t, $0.used) })
    }

    /// Spreads `weekUsed` over the hours of the current weekly window by an approximate cost weight
    /// (limits track cost more than raw tokens); earlier hours get the same % per weight. Each hour
    /// counts from its start, so the window edge is accurate to the hour.
    static func claudeEvents(_ hours: [HourTokens], weekUsed: Double, windowStart: Date) -> [UsageEvent] {
        let weighted = hours.compactMap { h -> UsageEvent? in
            let weight = h.input + 1.25 * h.cacheWrite + 0.1 * h.cacheRead + 5 * h.output
            return weight > 0 ? UsageEvent(t: h.hour, percent: weight) : nil
        }
        let inWindow = weighted.filter { $0.t >= HourTokens.start(of: windowStart.timeIntervalSince1970) }.reduce(0) { $0 + $1.percent }
        guard inWindow > 0 else { return [] }
        let ratio = weekUsed / inWindow
        return weighted.map { UsageEvent(t: $0.t, percent: $0.percent * ratio) }
    }

    /// Increases between consecutive weekly readings; after a weekly reset the new value counts as-is.
    static func codexEvents(_ samples: [(t: Double, used: Double)]) -> [UsageEvent] {
        let sorted = samples.sorted { $0.t < $1.t }
        return zip(sorted, sorted.dropFirst()).compactMap { previous, current in
            let delta = current.used >= previous.used ? current.used - previous.used : current.used
            return delta > 0 ? UsageEvent(t: current.t, percent: delta) : nil
        }
    }
}
