import Foundation
import Testing
@testable import Glance

/// What a refresh does with good, failed and stale readings.
@MainActor
struct StoreTests {
    private let account = AccountConfig(provider: .codex, path: "~/.codex-test")

    /// Answers with the given snapshots in order, then repeats the last one.
    private actor Script {
        var answers: [AccountSnapshot]
        var forced: [Bool] = []
        init(_ answers: [AccountSnapshot]) { self.answers = answers }
        func next(force: Bool) -> AccountSnapshot {
            forced.append(force)
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
    }

    private func reading(_ used: Double, at: TimeInterval, log: Bool = false) -> AccountSnapshot {
        var snap = AccountSnapshot()
        snap.windows = [UsageWindow(id: UsageWindow.weekID, label: UsageWindow.weekLabel, usedPercent: used, windowSeconds: 604_800)]
        snap.updatedAt = Date(timeIntervalSince1970: at)
        snap.isFromLog = log
        return snap
    }

    private func store(_ script: Script) -> UsageStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("glance-store-\(UUID().uuidString).json")
        return UsageStore(accounts: [account], weekHistory: WeekHistory(url: url)) { _, force in await script.next(force: force) }
    }

    private func used(_ store: UsageStore) -> Double? { store.snapshots[account.id]?.windows.first?.usedPercent }
    private func today(_ store: UsageStore) -> Double? { store.weekHistory.lastSevenDays(accountID: account.id).last?.used }

    /// What happened for real: 21 % → an old 5 % from the logs → 21 % counted as 21 % more use.
    @Test func oldNumbersFromTheLogsAreIgnored() async {
        let store = store(Script([reading(20, at: 1000), reading(5, at: 500, log: true), reading(21, at: 1200)]))
        await store.refresh()
        await store.refresh()
        #expect(used(store) == 20)
        await store.refresh()
        #expect(used(store) == 21)
        #expect(today(store) == 1)
    }

    @Test func newerNumbersFromTheLogsShowButAreNotRecorded() async {
        let store = store(Script([reading(20, at: 1000), reading(30, at: 1100, log: true), reading(31, at: 1200)]))
        await store.refresh()
        await store.refresh()
        #expect(used(store) == 30)
        #expect(today(store) == 0)
        await store.refresh()
        #expect(today(store) == 11)
    }

    @Test func aFailureKeepsTheLastNumbers() async {
        var failed = AccountSnapshot()
        failed.problem = .offline
        let store = store(Script([reading(20, at: 1000), failed]))
        await store.refresh()
        await store.refresh()
        #expect(used(store) == 20)
        #expect(store.snapshots[account.id]?.problem == .offline)
        #expect(store.snapshots[account.id]?.retryAt != nil)
    }

    @Test func refreshNowDuringARefreshRunsAfterIt() async {
        let script = Script([reading(1, at: 1)])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("glance-store-\(UUID().uuidString).json")
        let store = UsageStore(accounts: [account], weekHistory: WeekHistory(url: url)) { _, force in
            try? await Task.sleep(for: .milliseconds(100))
            return await script.next(force: force)
        }
        let running = Task { await store.refresh() }
        while !store.isRefreshing { await Task.yield() }
        await store.refresh()            // automatic: nothing to add
        await store.refresh(force: true) // the user's click
        await running.value
        #expect(await script.forced == [false, true])
        #expect(!store.isRefreshing)
    }

    @Test func openingThePanelDoesNotRepeatARecentRefresh() async {
        let script = Script([reading(1, at: 1)])
        let store = store(script)
        await store.refreshIfStale()
        await store.refreshIfStale()
        #expect(await script.forced == [false])
    }
}

/// Which low-usage alert goes out, and that it goes out once.
struct AlertTests {
    private func alert(_ left: Double, orange: Int? = 20, red: Int? = 5, orangeSent: Bool = false, redSent: Bool = false) -> UsageLevel? {
        Notifier.lowAlert(left: left, orange: orange, red: red, orangeSent: orangeSent, redSent: redSent)
    }

    @Test func oneAlertPerThreshold() {
        #expect(alert(21) == nil)
        #expect(alert(20) == .warning)
        #expect(alert(15, orangeSent: true) == nil)
        #expect(alert(4, orangeSent: true) == .critical)
        #expect(alert(4) == .critical) // both at once: only the red one
        #expect(alert(4, orangeSent: true, redSent: true) == nil)
    }

    @Test func switchedOffAlertsStaySilent() {
        #expect(alert(4, red: nil) == .warning)
        #expect(alert(4, orange: nil) == .critical)
        #expect(alert(15, orange: nil) == nil)
    }

    /// A reset at 12:30 can be read as 12:29:59 or 12:30:00, which round to different hours.
    @Test func theSameCycleCountsOnceEvenIfItsHourRoundsDifferently() {
        #expect(Notifier.wasSent("a|5h|1001", in: ["a|5h|1000"]))
        #expect(!Notifier.wasSent("a|5h|1005", in: ["a|5h|1000"])) // next cycle
        #expect(!Notifier.wasSent("b|5h|1000", in: ["a|5h|1000"]))
        #expect(!Notifier.wasSent("red|a|5h|1000", in: ["a|5h|1000"]))
        #expect(Notifier.wasSent("a|week|-", in: ["a|week|-"]))
    }

    /// Alerts scheduled for accounts that are off, hidden or muted, or for limits that are gone.
    @Test func unwantedResetAlerts() {
        let on = UUID(), unread = UUID(), off = UUID()
        let scheduled = ["reset|\(on)|5h", "reset|\(on)|5 horas", "reset|\(unread)|week", "reset|\(off)|5h", "update"]
        #expect(Notifier.unwantedResets(scheduled, accounts: [on: ["5h", "week"], unread: []])
                == ["reset|\(on)|5 horas", "reset|\(off)|5h"])
    }

    @Test func accountsKeepTheirThresholds() throws {
        var account = AccountConfig(provider: .claude, path: "~/.claude")
        #expect(try JSONDecoder().decode(AccountConfig.self, from: JSONEncoder().encode(account)) == account)
        account.thresholds = Thresholds(orange: 40, red: 15)
        #expect(try JSONDecoder().decode(AccountConfig.self, from: JSONEncoder().encode(account)) == account)
    }
}
