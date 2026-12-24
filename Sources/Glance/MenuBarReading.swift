/// What the menu bar item says about a provider: the lowest % left among its accounts.
struct MenuBarReading: Equatable {
    let provider: Provider
    let fiveHour: MenuBarLabel.Value?
    let week: MenuBarLabel.Value?

    /// The limits of each visible account and the thresholds that color them.
    init(provider: Provider, accounts: [(windows: [UsageWindow], thresholds: Thresholds)]) {
        self.provider = provider
        func lowest(_ isWanted: (UsageWindow) -> Bool) -> MenuBarLabel.Value? {
            accounts.compactMap { account in
                account.windows.first(where: isWanted).map { ($0.remainingPercent, account.thresholds) }
            }
            .min { $0.0 < $1.0 }
            .map { left, thresholds in .init(left: Int(left.rounded()), level: thresholds.level(left: left)) }
        }
        fiveHour = lowest(\.isFiveHour)
        week = lowest(\.isWeek)
    }

    /// "94/68". Plans without a 5-hour limit show just the weekly number instead of "–/36".
    func part(_ mode: MenuBarMode) -> MenuBarLabel.Part {
        let values = switch mode {
        case .both: [fiveHour, week]
        case .fiveHour: [fiveHour]
        case .week: [week]
        }
        return MenuBarLabel.Part(provider: provider, values: values.compactMap { $0 })
    }

    /// Both limits spelled out, whatever the menu bar shows.
    var description: String {
        let name = provider.title
        switch (fiveHour?.left, week?.left) {
        case let (short?, week?):
            return tr("\(name): te queda un \(short) % de las 5 horas y un \(week) % de la semana",
                      "\(name): \(short) % of the 5 hours and \(week) % of the week left")
        case let (nil, week?):
            return tr("\(name): te queda un \(week) % de la semana", "\(name): \(week) % of the week left")
        case let (short?, nil):
            return tr("\(name): te queda un \(short) % de las 5 horas", "\(name): \(short) % of the 5 hours left")
        default:
            return tr("\(name): sin datos todavía", "\(name): no data yet")
        }
    }

    /// One line per provider, and another when there's a new version. For the tooltip and VoiceOver.
    static func description(_ readings: [MenuBarReading], newVersion: String?) -> String {
        var lines = readings.map(\.description)
        if let newVersion { lines.append(tr("\(newVersion) disponible", "\(newVersion) available")) }
        return lines.isEmpty ? "Glance" : lines.joined(separator: "\n")
    }
}
