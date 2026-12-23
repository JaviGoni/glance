#if DEBUG
import Foundation

/// `swift run Glance --dump`: prints every account's snapshot, statistics and sessions, then exits.
/// Only in debug builds.
enum DebugDump {
    static func run() {
        Task { @MainActor in
            let store = UsageStore()
            await store.refresh()
            for account in store.accounts {
                let s = store.snapshots[account.id]
                print("[\(account.provider.title)] \(account.path) enabled=\(account.enabled)")
                print("  email=\(s?.email ?? "-") plan=\(s?.plan ?? "-") model=\(s?.model ?? "-")")
                for w in s?.windows ?? [] {
                    print("  \(w.label): \(w.usedPercent)% \(w.notStarted ? "sin usar" : "resets \(w.resetsAt.map { "\($0)" } ?? "-")") pace=\(store.pace(for: account, window: w).map { "\($0)" } ?? "-")")
                }
                if let credits = s?.resetCredits { print("  reinicios: \(credits) (usables ahora: \(s?.usableResetCredits ?? 0))") }
                let days = store.weekHistory.lastSevenDays(accountID: account.id)
                print("  7 días: " + days.map { "\(String(format: "%.1f", $0.used))\($0.estimated ? "e" : "")" }.joined(separator: " "))
                let c = store.weekHistory.weekComparison(accountID: account.id)
                print("  semana: \(String(format: "%.1f", c.current)) vs anterior \(String(format: "%.1f", c.previous))")
                if let rows = s?.breakdown, !rows.isEmpty { print("  desglose: " + rows.map { "\($0.name) \($0.percent)" }.joined(separator: ", ")) }
                if let note = s?.note { print("  note: \(note)") }
                if let problem = s?.problem { print("  problema: \(problem) — \(problem.message(for: account.provider))") }
            }
            let claude = store.accounts.filter { $0.provider == .claude }.map(\.url)
            let codex = store.accounts.filter { $0.provider == .codex }.map(\.url)
            let today = Calendar.current.startOfDay(for: Date())
            for (title, since) in [("hoy", today), ("7 días", today.addingTimeInterval(-6 * 86_400))] {
                let models = await Stats.tokens(claudeDirs: claude, codexDirs: codex, since: since)
                print("[tokens \(title)] " + models.map { "\($0.model): \(Int($0.total)) \($0.estimatedCost.map { String(format: "$%.2f", $0) } ?? "-")" }.joined(separator: " | "))
            }
            for session in await Stats.activeSessions(claudeDirs: claude, codexDirs: codex) {
                print("[sesión] \(session.provider.title) \(session.project) \(session.model ?? "-") \(session.lastActivity)")
            }
            for (provider, session) in await Stats.lastSessions(claudeDirs: claude, codexDirs: codex) {
                print("[última] \(provider.title) \(session.project) \(session.model ?? "-") \(session.lastActivity)")
            }
            exit(0)
        }
        RunLoop.main.run()
    }
}
#endif
