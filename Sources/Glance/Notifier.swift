import Foundation
import UserNotifications

/// Low-usage alerts (once per account and window cycle) and "your limit is back" alerts,
/// scheduled for the reset time so they arrive on time even between refreshes.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {

    /// "<account id>|<limit id>|<reset hour>", so a new window cycle can notify again.
    private var sent: [String]
    private let settings = AppSettings.shared

    override init() {
        sent = UserDefaults.standard.stringArray(forKey: DefaultsKey.notified) ?? []
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Shows it now, or when `trigger` says. A later one with the same `id` replaces it.
    private func send(_ id: String, title: String, body: String, trigger: UNNotificationTrigger? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func check(_ account: AccountConfig, name: String, windows: [UsageWindow]) {
        let center = UNUserNotificationCenter.current()
        let title = "\(account.provider.title) · \(name)"
        let thresholds = settings.thresholds(for: account)

        for window in windows {
            let resetID = "\(Self.resetPrefix)\(account.id)|\(window.id)"
            let isLow = thresholds.level(left: window.remainingPercent) != .normal
            guard !account.muted, isLow else {
                // Only a window that ran low gets a reset alert; one already scheduled stays unless silenced.
                if account.muted || !settings.resetAlerts {
                    center.removePendingNotificationRequests(withIdentifiers: [resetID])
                }
                continue
            }

            let cycle = window.resetsAt.map { String(Int(($0.timeIntervalSince1970 / 3600).rounded())) } ?? "-"
            let key = "\(account.id)|\(window.id)|\(cycle)"
            let redKey = "red|\(key)"
            let due = Self.lowAlert(left: window.remainingPercent, orange: settings.lowAlerts ? thresholds.orange : nil,
                                    red: settings.redAlerts ? thresholds.red : nil,
                                    orangeSent: Self.wasSent(key, in: sent), redSent: Self.wasSent(redKey, in: sent))
            let left = Int(window.remainingPercent.rounded())
            let resetText = window.resetsAt.map { tr(". Se reinicia \(UsageWindow.formatReset($0)).", ". Resets \(UsageWindow.formatReset($0)).") } ?? "."

            // Red (once per cycle). Crossing both thresholds between two readings only sends the red one.
            if due == .critical {
                sent += [redKey, key]
                send(redKey, title: title,
                     body: tr("Casi sin margen: te queda un \(left)% \(Self.limitName(window))",
                              "Almost out: \(left)% left \(Self.limitName(window))") + resetText)
            }
            // Orange (once per cycle).
            if due == .warning {
                sent.append(key)
                send(key, title: title,
                     body: tr("Te queda un \(left)% \(Self.limitName(window))", "You have \(left)% left \(Self.limitName(window))") + resetText)
            }

            if settings.resetAlerts, let reset = window.resetsAt, reset > Date() {
                // Same identifier replaces any earlier schedule for this window.
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(reset.timeIntervalSinceNow, 1), repeats: false)
                send(resetID, title: title,
                     body: tr("Vuelves a tener el 100 % \(Self.limitName(window))", "You're back to 100 % \(Self.limitName(window))"),
                     trigger: trigger)
            } else {
                center.removePendingNotificationRequests(withIdentifiers: [resetID])
            }
        }
        sent = Array(sent.suffix(200))
        UserDefaults.standard.set(sent, forKey: DefaultsKey.notified)
    }

    private nonisolated static let resetPrefix = "reset|"

    /// Cancels scheduled reset alerts except those of these accounts, given with the limits each has.
    func cancelResets(except accounts: [UUID: [String]]) {
        Task {
            let center = UNUserNotificationCenter.current()
            let scheduled = await center.pendingNotificationRequests().map(\.identifier)
            let unwanted = Self.unwantedResets(scheduled, accounts: accounts)
            if !unwanted.isEmpty { center.removePendingNotificationRequests(withIdentifiers: unwanted) }
        }
    }

    /// An account without limits hasn't been read yet, so all of its alerts stay.
    nonisolated static func unwantedResets(_ scheduled: [String], accounts: [UUID: [String]]) -> [String] {
        scheduled.filter { id in
            guard id.hasPrefix(resetPrefix) else { return false }
            let parts = id.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3, let account = UUID(uuidString: parts[1]), let limits = accounts[account] else { return true }
            return !limits.isEmpty && !limits.contains(parts[2])
        }
    }

    /// Which low-usage alert to send now, if any. `orange` and `red` are the % left that trigger each
    /// one, nil when it's switched off.
    nonisolated static func lowAlert(left: Double, orange: Int?, red: Int?, orangeSent: Bool, redSent: Bool) -> UsageLevel? {
        if let red, left <= Double(red), !redSent { return .critical }
        if let orange, left <= Double(orange), !orangeSent { return .warning }
        return nil
    }

    /// Whether this cycle's alert already went out. Keys end in the reset time rounded to the hour, and
    /// one that falls near the half hour can round either way between readings, so its neighbours count.
    nonisolated static func wasSent(_ key: String, in sent: [String]) -> Bool {
        guard let bar = key.lastIndex(of: "|"), let hour = Int(key[key.index(after: bar)...]) else { return sent.contains(key) }
        return (hour - 1...hour + 1).contains { sent.contains(key[...bar] + String($0)) }
    }

    /// Morning summary, once a day from the chosen hour and for 3 hours after it (if the Mac was
    /// asleep at that time); later than that the day is skipped.
    func sendDailySummaryIfDue(lines: [String]) {
        guard !lines.isEmpty else { return }
        let now = Date()
        let today = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        guard Self.isSummaryDue(at: Calendar.current.component(.hour, from: now), from: settings.dailySummaryHour, today: today,
                                lastSent: UserDefaults.standard.string(forKey: DefaultsKey.dailySummaryDate)) else { return }
        UserDefaults.standard.set(today, forKey: DefaultsKey.dailySummaryDate)

        send("summary|\(today)", title: tr("Tu resumen de hoy", "Your summary for today"),
             body: lines.joined(separator: "\n"))
    }

    nonisolated static func isSummaryDue(at hour: Int, from start: Int?, today: String, lastSent: String?) -> Bool {
        guard let start else { return false }
        return (start..<start + 3).contains(hour) && lastSent != today
    }

    /// Once per outage: when an account starts needing the user (see `deservesAlert`). Cleared when it works again,
    /// so a later outage notifies again.
    func checkConnection(_ account: AccountConfig, name: String, problem: AccountProblem?) {
        var broken = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.brokenAccounts) ?? [])
        let key = account.id.uuidString
        guard let problem, problem.needsUser else {
            if broken.remove(key) != nil { UserDefaults.standard.set(Array(broken), forKey: DefaultsKey.brokenAccounts) }
            return
        }
        guard !broken.contains(key), problem.deservesAlert(now: Date()) else { return }
        broken.insert(key)
        UserDefaults.standard.set(Array(broken), forKey: DefaultsKey.brokenAccounts)
        guard settings.connectionAlerts, !account.muted else { return }

        let command = account.provider == .claude ? "claude" : "codex"
        send("broken|\(key)", title: "\(account.provider.title) · \(name)",
             body: problem.needsLogin
                 ? tr("Glance ha perdido la sesión y no puede leer tu uso. Abre \(command) en la terminal e inicia sesión.",
                      "Glance lost the session and can't read your usage. Open \(command) in the terminal and sign in.")
                 : tr("Hace días que no usas \(account.provider.title) y Glance no puede leer tu uso. Abre \(account.provider.title) y envía un mensaje para recuperarlo.",
                      "You haven't used \(account.provider.title) for days and Glance can't read your usage. Open \(account.provider.title) and send a message to get it back."))
    }

    /// Once per session, during its last day, so there's time to sign in before it stops working.
    func checkSessionEnd(_ account: AccountConfig, name: String, endsAt: Date?) {
        guard settings.connectionAlerts, !account.muted, let endsAt else { return }
        var sent = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionEndSent) as? [String: Double] ?? [:]
        let key = account.id.uuidString
        guard Self.shouldWarn(endsAt: endsAt, lastWarned: sent[key].map(Date.init(timeIntervalSince1970:)), now: Date()) else { return }
        sent[key] = endsAt.timeIntervalSince1970
        UserDefaults.standard.set(sent, forKey: DefaultsKey.sessionEndSent)

        let time = UsageWindow.formatTime(endsAt)
        let when = Calendar.current.isDateInToday(endsAt) ? tr("hoy a las \(time)", "today at \(time)")
                                                          : tr("mañana a las \(time)", "tomorrow at \(time)")
        send("sessionEnd|\(key)", title: "\(account.provider.title) · \(name)",
             body: tr("La sesión caduca \(when). Ejecuta claude y escribe /login para renovarla.",
                      "The session expires \(when). Run claude and type /login to renew it."))
    }

    /// Once per published build. Clicking it opens the panel, where the install button is.
    func notifyUpdate(_ release: UpdateRelease) {
        guard settings.updateAlerts, UserDefaults.standard.integer(forKey: DefaultsKey.updateNotified) < release.build else { return }
        UserDefaults.standard.set(release.build, forKey: DefaultsKey.updateNotified)
        send("update", title: tr("Hay una nueva versión de Glance", "There's a new version of Glance"),
             body: tr("Pulsa aquí para instalar \(release.title(currentVersion: appShortVersion)).",
                      "Click here to install \(release.title(currentVersion: appShortVersion))."))
    }

    /// `lastWarned` is the end date of the session already warned about; the same session can
    /// report it with slight differences.
    nonisolated static func shouldWarn(endsAt: Date, lastWarned: Date?, now: Date) -> Bool {
        let left = endsAt.timeIntervalSince(now)
        guard left > 0, left <= 86_400 else { return false }
        return lastWarned.map { abs($0.timeIntervalSince(endsAt)) > 3600 } ?? true
    }

    /// At most one per account and window length: one every 5 h for the 5-hour limit, one every 7 days
    /// for the weekly one. Fires when the forecast says the window runs out soon (within 1 h for the
    /// 5-hour limit, within a day for the weekly one) and before it resets.
    func checkPace(_ account: AccountConfig, name: String, window: UsageWindow, pace: Pace?) {
        guard settings.paceAlerts, !account.muted, case let .runsOut(date)? = pace else { return }
        let length = window.windowSeconds ?? 18_000
        let left = date.timeIntervalSinceNow
        let key = "\(account.id)|\(window.id)"
        var lastSent = UserDefaults.standard.dictionary(forKey: DefaultsKey.paceSent) as? [String: Double] ?? [:]
        guard Self.isPaceDue(left: left, length: length, sinceLast: lastSent[key].map { Date().timeIntervalSince1970 - $0 }) else { return }
        lastSent[key] = Date().timeIntervalSince1970
        UserDefaults.standard.set(lastSent, forKey: DefaultsKey.paceSent)

        let duration = UsageWindow.durationFormatter.string(from: left) ?? ""
        let limit = window.isWeek
            ? tr("el límite semanal", "the weekly limit")
            : window.isFiveHour ? tr("las 5 horas", "the 5-hour limit") : window.label
        send("pace|\(key)", title: "\(account.provider.title) · \(name)",
             body: tr("A este ritmo te quedas sin \(limit) en \(duration)", "At this pace you'll run out of \(limit) in \(duration)"))
    }

    /// `left`: seconds until it runs out. `sinceLast`: seconds since the last alert for that limit; by
    /// elapsed time, not by reset time, which can shift slightly between readings.
    nonisolated static func isPaceDue(left: TimeInterval, length: TimeInterval, sinceLast: TimeInterval?) -> Bool {
        let horizon: TimeInterval = length <= 18_000 ? 3600 : 86_400
        return left > 0 && left <= horizon && (sinceLast ?? .infinity) >= length
    }

    /// "de las 5 horas" / "del límite semanal" (English: "of the 5-hour limit" / "of the weekly limit").
    private static func limitName(_ window: UsageWindow) -> String {
        if window.isWeek { return tr("del límite semanal", "of the weekly limit") }
        if window.isFiveHour { return tr("de las 5 horas", "of the 5-hour limit") }
        return tr("de \(window.label)", "of the \(window.label) limit")
    }

    static let openPanelRequest = Notification.Name("GlanceOpenPanel")

    /// Clicking any notification opens the usage panel under the menu bar icon, nothing else.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { NotificationCenter.default.post(name: Self.openPanelRequest, object: nil) }
    }

    // Menu bar apps count as frontmost while the panel is open; show banners anyway.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
