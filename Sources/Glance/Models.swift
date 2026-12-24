import Foundation

enum Provider: String, Codable, CaseIterable, Sendable {
    case claude
    case codex

    var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "asterisk"
        case .codex: "hexagon"
        }
    }

    /// Web page with the account's usage, opened from the panel.
    var usageURL: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .codex: URL(string: "https://chatgpt.com/codex/settings/usage")!
        }
    }

    var defaultPath: String {
        switch self {
        case .claude: "~/.claude"
        case .codex: "~/.codex"
        }
    }
}

/// One account = one config folder (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`).
struct AccountConfig: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var provider: Provider
    var path: String
    var enabled: Bool = true
    /// Shown in the panel but never notifies.
    var muted: Bool = false
    /// Its own orange and red thresholds; nil follows the ones in Ajustes → Notificaciones.
    var thresholds: Thresholds?

    init(provider: Provider, path: String) {
        self.provider = provider
        self.path = path
    }

    // Tolerates accounts saved before a field existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        provider = try c.decode(Provider.self, forKey: .provider)
        path = try c.decode(String.self, forKey: .path)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        thresholds = try c.decodeIfPresent(Thresholds.self, forKey: .thresholds)
    }

    var url: URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
    var isDefaultFolder: Bool { url.standardizedFileURL == URL(fileURLWithPath: (provider.defaultPath as NSString).expandingTildeInPath).standardizedFileURL }
}

struct UsageWindow: Hashable, Sendable, Identifiable {
    /// Which limit it is, the same in every language: `fiveHourID`, `weekID`, or for any other one
    /// the API's own key or its length. Alerts and forecasts are kept by this.
    var id: String
    /// What the panel calls it.
    var label: String
    var usedPercent: Double
    var resetsAt: Date?
    /// The window hasn't started yet (nothing used since the last reset), so `resetsAt` is meaningless.
    var notStarted = false
    /// Window length in seconds (5 h = 18 000, week = 604 800), used to estimate the pace.
    var windowSeconds: Double?

    /// What's left to use, which is what the UI shows.
    var remainingPercent: Double { min(max(100 - usedPercent, 0), 100) }

    static let fiveHourID = "5h"
    static let weekID = "week"
    static let fiveHourLabel = tr("5 horas", "5 hours")
    static let weekLabel = tr("Semana", "Week")

    var isFiveHour: Bool { id == Self.fiveHourID }
    var isWeek: Bool { id == Self.weekID }

    static func formatTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "21:10" today, "sáb 23:00" otherwise.
    static func formatReset(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: date)
    }

    /// "15:30", "en 2 h 10 min" or "15:30 · 2 h 10 min", per Ajustes → Apariencia; "sin usar" if not started.
    @MainActor
    var resetText: String {
        if notStarted { return tr("sin usar", "unused") }
        guard let resetsAt else { return "" }
        let time = Self.formatReset(resetsAt)
        let left = Self.durationFormatter.string(from: max(resetsAt.timeIntervalSinceNow, 60)) ?? ""
        switch AppSettings.shared.resetDisplay {
        case .time: return time
        case .countdown: return tr("en \(left)", "in \(left)")
        case .both: return "\(time) · \(left)"
        }
    }

    /// "40 min", "2 h 10 min", "3 d 4 h".
    static let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        f.calendar = calendar
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .short
        f.maximumUnitCount = 2
        return f
    }()
}

enum UsageLevel: Sendable {
    case normal, warning, critical
}

struct UsageSample: Sendable {
    var date: Date
    var used: Double
    var resetsAt: Date?
}

/// Pace forecast for one window.
enum Pace: Equatable, Sendable {
    /// Runs out at this time, before the window resets.
    case runsOut(Date)
    /// At the current pace there's enough until the reset.
    case lasts

    /// When the window runs out at the current pace, `.lasts` if it reaches its reset first, or nil
    /// without enough data. Uses the last hour of readings when they span ≥ 10 min, else the average
    /// since the window started.
    static func forecast(window: UsageWindow, samples: [UsageSample], now: Date) -> Pace? {
        guard window.usedPercent >= 1, !window.notStarted else { return nil }
        var rate: Double? // % per second

        let recent = samples.filter { now.timeIntervalSince($0.date) <= 3600 }
        if let first = recent.first, let last = recent.last, last.date.timeIntervalSince(first.date) >= 600 {
            rate = (last.used - first.used) / last.date.timeIntervalSince(first.date)
        } else if let reset = window.resetsAt, let length = window.windowSeconds {
            let elapsed = now.timeIntervalSince(reset.addingTimeInterval(-length))
            if elapsed >= 600 { rate = window.usedPercent / elapsed }
        }

        guard let rate else { return nil }
        guard rate > 0 else { return .lasts }
        let runsOut = now.addingTimeInterval((100 - window.usedPercent) / rate)
        if let reset = window.resetsAt, runsOut >= reset { return .lasts }
        return .runsOut(runsOut)
    }
}

struct AccountSnapshot: Sendable {
    var email: String?
    var plan: String?
    var model: String?
    var windows: [UsageWindow] = []
    /// Paid extra usage on Claude (beyond the plan limits), from the usage API.
    var extraCredits: ExtraCredits?
    /// Where the weekly Claude usage went (Claude Code, Chats, Cowork…), from the usage API.
    var breakdown: [(name: String, percent: Double)] = []
    /// Past weekly usage rebuilt from local logs, for the 7-day chart before Glance was recording.
    var usageEvents: [UsageEvent] = []
    /// Free full limit resets left (Codex only; Claude's API has no equivalent).
    var resetCredits: Int?
    /// How many of those can be used right now.
    var usableResetCredits: Int?
    /// When the usage numbers were produced (API call time, or log timestamp for offline data).
    var updatedAt: Date?
    /// The numbers come from the CLI's logs, not from the API: they can be hours old or incomplete.
    var isFromLog = false
    /// Non-fatal info, e.g. "datos del último log".
    var note: String?
    /// Why the usage couldn't be read this time, if it couldn't.
    var problem: AccountProblem?
    /// When the account's session ends for good and needs a new sign-in (Claude only).
    var sessionEndsAt: Date?
    /// When Glance will try this account again after a passing problem.
    var retryAt: Date?

    /// Whether these numbers should replace the ones on screen: not when the round brought none, nor
    /// when it could only find older ones in the logs.
    func isNewer(than previous: AccountSnapshot?) -> Bool {
        guard let previous, !previous.windows.isEmpty else { return true }
        if windows.isEmpty { return false }
        guard isFromLog else { return true }
        return (updatedAt ?? .distantPast) > (previous.updatedAt ?? .distantPast)
    }

    /// The numbers already on screen with what this round did find out.
    func keepingNumbers(of previous: AccountSnapshot) -> AccountSnapshot {
        var merged = previous
        merged.problem = problem
        merged.retryAt = retryAt
        merged.model = model ?? previous.model
        return merged
    }
}

/// Usage paid beyond the plan: Claude's extra usage this month (money) or Codex credits.
struct ExtraCredits: Sendable {
    var enabled: Bool
    var used: Double
    var limit: Double?
    /// ISO currency code ("USD") for money, nil for Codex credits.
    var currency: String?
    var percent: Double?
}
