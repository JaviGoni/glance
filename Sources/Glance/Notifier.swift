import Foundation
import UserNotifications

/// Low-usage alerts (once per account and window cycle) and "your limit is back" alerts,
/// scheduled for the reset time so they arrive on time even between refreshes.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {

    /// "<account id>|<window label>|<reset hour>", so a new window cycle can notify again.
    private var sent: [String]
    private let settings = AppSettings.shared

    override init() {
        sent = UserDefaults.standard.stringArray(forKey: DefaultsKey.notified) ?? []
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func check(_ account: AccountConfig, name: String, windows: [UsageWindow]) {
        let center = UNUserNotificationCenter.current()
        let title = "\(account.provider.title) · \(name)"

        for window in windows {
            let resetID = "reset|\(account.id)|\(window.label)"
            let isLow = window.remainingPercent <= Double(settings.alertRemaining)
            guard !account.muted, isLow else {
                // Only a window that ran low gets a reset alert; one already scheduled stays unless silenced.
                if account.muted || !settings.resetAlerts {
                    center.removePendingNotificationRequests(withIdentifiers: [resetID])
                }
                continue
            }

            let cycle = window.resetsAt.map { String(Int(($0.timeIntervalSince1970 / 3600).rounded())) } ?? "-"
            let key = "\(account.id)|\(window.label)|\(cycle)"
            let redKey = "red|\(key)"
            let due = Self.lowAlert(left: window.remainingPercent, orange: settings.lowAlerts ? settings.alertRemaining : nil,
                                    red: settings.redAlerts ? settings.redRemaining : nil,
                                    orangeSent: Self.wasSent(key, in: sent), redSent: Self.wasSent(redKey, in: sent))
            let left = Int(window.remainingPercent.rounded())
            let resetText = window.resetsAt.map { tr(". Se reinicia \(UsageWindow.formatReset($0)).", ". Resets \(UsageWindow.formatReset($0)).") } ?? "."

            // Red (once per cycle). Crossing both thresholds between two readings only sends the red one.
            if due == .critical {
                sent += [redKey, key]
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = tr("Casi sin margen: te queda un \(left)% \(Self.limitName(window.label))",
                                  "Almost out: \(left)% left \(Self.limitName(window.label))") + resetText
                content.sound = .default
                center.add(UNNotificationRequest(identifier: redKey, content: content, trigger: nil))
            }
            // Orange (once per cycle).
            if due == .warning {
                sent.append(key)
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = tr("Te queda un \(left)% \(Self.limitName(window.label))", "You have \(left)% left \(Self.limitName(window.label))") + resetText
                content.sound = .default
                center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
            }

            if settings.resetAlerts, let reset = window.resetsAt, reset > Date() {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = tr("Vuelves a tener el 100 % \(Self.limitName(window.label))", "You're back to 100 % \(Self.limitName(window.label))")
                content.sound = .default
                // Same identifier replaces any earlier schedule for this window.
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(reset.timeIntervalSinceNow, 1), repeats: false)
                center.add(UNNotificationRequest(identifier: resetID, content: content, trigger: trigger))
            } else {
                center.removePendingNotificationRequests(withIdentifiers: [resetID])
            }
        }
        sent = Array(sent.suffix(200))
        UserDefaults.standard.set(sent, forKey: DefaultsKey.notified)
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
        guard let start = settings.dailySummaryHour, !lines.isEmpty else { return }
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        guard (start..<start + 3).contains(hour) else { return }
        let today = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        guard UserDefaults.standard.string(forKey: DefaultsKey.dailySummaryDate) != today else { return }
        UserDefaults.standard.set(today, forKey: DefaultsKey.dailySummaryDate)

        let content = UNMutableNotificationContent()
        content.title = tr("Tu resumen de hoy", "Your summary for today")
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "summary|\(today)", content: content, trigger: nil))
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
        let content = UNMutableNotificationContent()
        content.title = "\(account.provider.title) · \(name)"
        content.body = problem.needsLogin
            ? tr("Glance ha perdido la sesión y no puede leer tu uso. Abre \(command) en la terminal e inicia sesión.",
                 "Glance lost the session and can't read your usage. Open \(command) in the terminal and sign in.")
            : tr("Hace días que no usas \(account.provider.title) y Glance no puede leer tu uso. Abre \(account.provider.title) y envía un mensaje para recuperarlo.",
                 "You haven't used \(account.provider.title) for days and Glance can't read your usage. Open \(account.provider.title) and send a message to get it back.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "broken|\(key)", content: content, trigger: nil))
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
        let content = UNMutableNotificationContent()
        content.title = "\(account.provider.title) · \(name)"
        content.body = tr("La sesión caduca \(when). Ejecuta claude y escribe /login para renovarla.",
                          "The session expires \(when). Run claude and type /login to renew it.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "sessionEnd|\(key)", content: content, trigger: nil))
    }

    /// Once per published build. Clicking it opens the panel, where the install button is.
    func notifyUpdate(_ release: UpdateRelease) {
        guard settings.updateAlerts, UserDefaults.standard.integer(forKey: DefaultsKey.updateNotified) < release.build else { return }
        UserDefaults.standard.set(release.build, forKey: DefaultsKey.updateNotified)
        let content = UNMutableNotificationContent()
        content.title = tr("Hay una nueva versión de Glance", "There's a new version of Glance")
        content.body = tr("Pulsa aquí para instalar \(release.title(currentVersion: appShortVersion)).",
                          "Click here to install \(release.title(currentVersion: appShortVersion)).")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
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
        let horizon: TimeInterval = length <= 18_000 ? 3600 : 86_400
        guard left > 0, left <= horizon else { return }

        // Cooldown by elapsed time, not by reset time, which can shift slightly between readings.
        let key = "\(account.id)|\(window.label)"
        var lastSent = UserDefaults.standard.dictionary(forKey: DefaultsKey.paceSent) as? [String: Double] ?? [:]
        if let last = lastSent[key], Date().timeIntervalSince1970 - last < length { return }
        lastSent[key] = Date().timeIntervalSince1970
        UserDefaults.standard.set(lastSent, forKey: DefaultsKey.paceSent)

        let duration = Self.durationFormatter.string(from: left) ?? ""
        let limit = window.label == UsageWindow.weekLabel
            ? tr("el límite semanal", "the weekly limit")
            : window.label == UsageWindow.fiveHourLabel ? tr("las 5 horas", "the 5-hour limit") : window.label
        let content = UNMutableNotificationContent()
        content.title = "\(account.provider.title) · \(name)"
        content.body = tr("A este ritmo te quedas sin \(limit) en \(duration)", "At this pace you'll run out of \(limit) in \(duration)")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pace|\(key)", content: content, trigger: nil))
    }

    /// "40 min", "1 h 20 min", "2 d 3 h".
    private static let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        f.calendar = calendar
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .short
        f.maximumUnitCount = 2
        return f
    }()

    /// "de las 5 horas" / "del límite semanal" (English: "of the 5-hour limit" / "of the weekly limit").
    private static func limitName(_ label: String) -> String {
        if label == UsageWindow.weekLabel { return tr("del límite semanal", "of the weekly limit") }
        if label == UsageWindow.fiveHourLabel { return tr("de las \(label)", "of the 5-hour limit") }
        return tr("de \(label)", "of the \(label) limit")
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
