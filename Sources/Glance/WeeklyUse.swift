import Foundation

/// Turns readings of a weekly limit into how much was used between them.
enum WeeklyUse {
    /// What each reading adds. Within a week the % only goes up, so one that comes back lower is a
    /// correction (or an old number) and adds nothing until the highest one is passed. After a
    /// reset the new value counts as-is.
    static func increases(_ readings: [WeeklyReading]) -> [UsageEvent] {
        guard var previous = readings.first else { return [] }
        var highest = previous.used
        var events: [UsageEvent] = []
        for reading in readings.dropFirst() {
            if isNewCycle(from: previous, to: reading) { highest = 0 }
            if reading.used > highest {
                events.append(UsageEvent(t: reading.t, percent: reading.used - highest))
                highest = reading.used
            }
            previous = reading
        }
        return events
    }

    /// Whether the limit was reset between two readings, by its reset date. When that doesn't settle
    /// it (no date, or moved by less than a week, as when Codex resets a limit early), by the % dropping
    /// to less than half.
    static func isNewCycle(from previous: WeeklyReading, to current: WeeklyReading) -> Bool {
        if let before = previous.resetsAt, let after = current.resetsAt {
            if after - before > 6 * 86_400 { return true }
            if abs(after - before) < 3600 { return false }
        }
        return current.used < previous.used / 2
    }
}
