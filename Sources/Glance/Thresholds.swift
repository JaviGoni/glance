/// What's left (%) when a limit turns orange and red, which is also when its alerts go out.
/// In steps of 5, and red always below orange.
struct Thresholds: Codable, Hashable, Sendable {
    static let orangeRange = 10...50

    var orange: Int { didSet { red = min(red, redRange.upperBound) } }
    var red: Int

    /// Values out of range move to the nearest valid one.
    init(orange: Int, red: Int) {
        self.orange = min(max(orange / 5 * 5, Self.orangeRange.lowerBound), Self.orangeRange.upperBound)
        self.red = 5
        self.red = min(max(red / 5 * 5, redRange.lowerBound), redRange.upperBound)
    }

    /// From 5 % up to half of the orange one (25 % → up to 10 %).
    var redRange: ClosedRange<Int> { 5...max(5, orange / 2 / 5 * 5) }

    func level(left: Double) -> UsageLevel {
        if left <= Double(red) { return .critical }
        if left <= Double(orange) { return .warning }
        return .normal
    }
}
