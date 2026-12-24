import Foundation
import Observation

@MainActor
@Observable
final class UsageStore {
    private static let refreshInterval: Duration = .seconds(300)

    var accounts: [AccountConfig] = [] {
        didSet { save() }
    }
    var snapshots: [UUID: AccountSnapshot] = [:]
    var isRefreshing = false

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var summaryLoop: Task<Void, Never>?
    /// Recent readings per "<account id>|<limit id>", for the pace forecast. In memory only:
    /// after a restart the forecast falls back to the window's average pace.
    @ObservationIgnored private var history: [String: [UsageSample]] = [:]
    @ObservationIgnored let weekHistory: WeekHistory
    /// Reads one account (`true` when the user asked for it); tests pass their own.
    @ObservationIgnored private let fetch: Fetch
    /// "Actualizar ahora" was clicked during a refresh: do another one, forced, right after.
    @ObservationIgnored private var forceAgain = false
    @ObservationIgnored private let notifier: Notifier?
    /// Accounts waiting to be retried after a passing problem: failures in a row and when.
    @ObservationIgnored private var retries: [UUID: (failures: Int, at: Date)] = [:]
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh = Date.distantPast

    typealias Fetch = @Sendable (AccountConfig, Bool) async -> AccountSnapshot

    /// For tests: these accounts only, nothing read from or saved to the user's data, no refresh loops.
    init(accounts: [AccountConfig], weekHistory: WeekHistory, defaults: UserDefaults, fetch: @escaping Fetch) {
        self.defaults = defaults
        self.accounts = accounts
        self.weekHistory = weekHistory
        self.fetch = fetch
        notifier = nil
    }

    init(notifier: Notifier? = nil) {
        self.notifier = notifier
        defaults = .standard
        weekHistory = WeekHistory()
        fetch = { account, force in
            switch account.provider {
            case .claude: await ClaudeFetcher.fetch(account, force: force)
            case .codex: await CodexFetcher.fetch(account)
            }
        }
        if let data = defaults.data(forKey: DefaultsKey.accounts),
           let saved = try? JSONDecoder().decode([AccountConfig].self, from: data) {
            accounts = saved
        }
        discoverNewFolders()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
        // Wake up right at the summary hour instead of waiting for the next 5-minute refresh.
        summaryLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let hour = AppSettings.shared.dailySummaryHour else {
                    try? await Task.sleep(for: .seconds(3600)) // off: check again later in case it's turned on
                    continue
                }
                let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime) ?? Date().addingTimeInterval(86_400)
                try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 1)))
                await self?.refresh()
            }
        }
    }

    /// Enabled accounts of a provider, or none when the provider is hidden in Settings.
    func accounts(for provider: Provider) -> [AccountConfig] {
        guard !AppSettings.shared.hiddenProviders.contains(provider) else { return [] }
        return accounts.filter { $0.provider == provider && $0.enabled }
    }

    /// What the menu bar says about a provider; nil when none of its accounts are visible.
    func menuBarReading(for provider: Provider) -> MenuBarReading? {
        let accounts = accounts(for: provider)
        guard !accounts.isEmpty else { return nil }
        return MenuBarReading(provider: provider, accounts: accounts.map {
            (snapshots[$0.id]?.windows ?? [], AppSettings.shared.thresholds(for: $0))
        })
    }

    /// Reads every visible account, except those still waiting out a retry delay; `force` (the
    /// panel's "Actualizar ahora") reads them all anyway, after the current refresh if there's one.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else {
            if force { forceAgain = true }
            return
        }
        isRefreshing = true
        defer { isRefreshing = false; scheduleRetry() }
        await readAccounts(force: force)
        while forceAgain {
            forceAgain = false
            await readAccounts(force: true)
        }
        cancelUnwantedResetAlerts()
        notifier?.sendDailySummaryIfDue(lines: dailySummaryLines())
    }

    /// The panel was opened: numbers more than a minute old are read again.
    func refreshIfStale() async {
        guard Date().timeIntervalSince(lastRefresh) > 60 else { return }
        await refresh()
    }

    /// Cancels "your limit is back" alerts of accounts that are now off, hidden or muted.
    func cancelUnwantedResetAlerts() {
        let active = Provider.allCases.flatMap { accounts(for: $0) }.filter { !$0.muted }
        let limits = active.map { ($0.id, (snapshots[$0.id]?.windows ?? []).map(\.id)) }
        notifier?.cancelResets(except: Dictionary(limits) { first, _ in first })
    }

    private func readAccounts(force: Bool) async {
        lastRefresh = Date()
        let now = Date()
        let targets = accounts.filter {
            $0.enabled && !AppSettings.shared.hiddenProviders.contains($0.provider)
                && (force || (retries[$0.id]?.at ?? .distantPast) <= now)
        }
        let fetch = fetch
        await withTaskGroup(of: (UUID, AccountSnapshot).self) { group in
            for account in targets {
                group.addTask { (account.id, await fetch(account, force)) }
            }
            for await (id, result) in group {
                guard accounts.contains(where: { $0.id == id }) else { continue } // removed meanwhile
                var snap = result
                if let account = targets.first(where: { $0.id == id }) {
                    notifier?.checkConnection(account, name: displayName(account), problem: snap.problem)
                    notifier?.checkSessionEnd(account, name: displayName(account), endsAt: snap.sessionEndsAt)
                }
                // Passing problems retry by themselves, waiting longer after each failure in a row.
                let failures = (retries[id]?.failures ?? 0) + 1
                if let delay = snap.problem?.retryDelay(failures: failures) {
                    retries[id] = (failures, Date().addingTimeInterval(delay))
                    snap.retryAt = retries[id]?.at
                } else {
                    retries[id] = nil
                }
                // Keep the last good numbers if this round failed or only found older ones.
                if let previous = snapshots[id], !snap.isNewer(than: previous) {
                    snapshots[id] = snap.keepingNumbers(of: previous)
                    continue
                }
                snapshots[id] = snap
                // Numbers from the logs are only for showing: in the history they'd look like use
                // that went down and up again, and count twice.
                if !snap.isFromLog { record(snap, for: id) }
                guard let account = targets.first(where: { $0.id == id }) else { continue }
                notifier?.check(account, name: displayName(account), windows: snap.windows)
                guard !snap.isFromLog else { continue }
                for window in snap.windows {
                    notifier?.checkPace(account, name: displayName(account), window: window,
                                        pace: pace(for: account, window: window))
                }
            }
        }
    }

    /// Wakes up for the earliest pending retry.
    private func scheduleRetry() {
        retryTask?.cancel()
        guard let earliest = retries.values.map(\.at).min() else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(earliest.timeIntervalSinceNow, 1)))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// The network is back: accounts waiting because they were offline can try right away.
    func retryOfflineAccountsNow() async {
        let offline = retries.filter { id, _ in snapshots[id]?.problem == .offline }.keys
        guard !offline.isEmpty else { return }
        offline.forEach { retries[$0] = nil }
        await refresh()
    }

    private func record(_ snap: AccountSnapshot, for id: UUID) {
        let now = Date()
        if let week = snap.windows.first(where: \.isWeek) {
            weekHistory.record(accountID: id, weekUsed: week.usedPercent, resetsAt: week.resetsAt)
            if !snap.usageEvents.isEmpty { weekHistory.setEstimates(accountID: id, events: snap.usageEvents) }
        }
        for window in snap.windows {
            let key = "\(id)|\(window.id)"
            // Keep the last 2 h of the current cycle only (a reset starts a new cycle).
            var samples = (history[key] ?? []).filter {
                now.timeIntervalSince($0.date) < 7200 && Self.sameCycle($0.resetsAt, window.resetsAt)
            }
            samples.append(UsageSample(date: now, used: window.usedPercent, resetsAt: window.resetsAt))
            history[key] = samples
        }
    }

    /// When the window runs out at the current pace, or `.lasts` if it reaches its reset first.
    /// Uses the last hour of readings when there are ≥ 10 min of them, else the average since the window started.
    func pace(for account: AccountConfig, window: UsageWindow) -> Pace? {
        Pace.forecast(window: window, samples: history["\(account.id)|\(window.id)"] ?? [], now: Date())
    }

    private static func sameCycle(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) < 120
    }

    /// Folders of accounts the user removed, so they don't come back by themselves at the next launch.
    @ObservationIgnored private let defaults: UserDefaults
    private var removedFolders: Set<String> {
        get { Set(defaults.stringArray(forKey: DefaultsKey.removedFolders) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: DefaultsKey.removedFolders) }
    }

    /// Glance forgets the account: its numbers, its history and Glance's own copy of the session.
    /// The folder and the CLI's session aren't touched.
    func removeAccount(_ id: UUID) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        removedFolders.insert(account.url.standardizedFileURL.path)
        accounts.removeAll { $0.id == id }
        snapshots[id] = nil
        retries[id] = nil
        weekHistory.forget(accountID: id)
        if account.provider == .claude { try? FileManager.default.removeItem(at: ClaudeSession.ownCopy(of: account)) }
    }

    /// Moves an account up (-1) or down (+1) among the accounts of its provider; that order is the
    /// order in the panel.
    func moveAccount(_ id: UUID, by offset: Int) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        let sameProvider = accounts.indices.filter { accounts[$0].provider == account.provider }
        guard let position = sameProvider.firstIndex(where: { accounts[$0].id == id }),
              sameProvider.indices.contains(position + offset) else { return }
        accounts.swapAt(sameProvider[position], sameProvider[position + offset])
    }

    /// One line per visible account: what's left of the week now and what was used yesterday.
    private func dailySummaryLines() -> [String] {
        AppSettings.shared.providerOrder.flatMap { provider -> [String] in
            let accounts = self.accounts(for: provider)
            return accounts.compactMap { account in
                guard let week = snapshots[account.id]?.windows.first(where: { $0.isWeek }) else { return nil }
                let left = Int(week.remainingPercent.rounded())
                let days = weekHistory.lastSevenDays(accountID: account.id)
                let yesterday = days.count >= 2 ? Int(days[days.count - 2].used.rounded()) : 0
                let who = accounts.count > 1 ? "\(provider.title) · \(displayName(account))" : provider.title
                return tr("\(who): empiezas con un \(left) % de la semana; ayer gastaste un \(yesterday) %.",
                          "\(who): you start with \(left) % of the week; yesterday you used \(yesterday) %.")
            }
        }
    }

    /// Adds `~/.claude*` and `~/.codex*` folders that look like config dirs and aren't tracked yet.
    /// The ones the user removed only count when they ask to look for folders (`includingRemoved`).
    func discoverNewFolders(includingRemoved: Bool = false, in home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        if includingRemoved { removedFolders = [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let known = Set(accounts.map { $0.url.standardizedFileURL.path }).union(removedFolders)
        for name in names.sorted() {
            let url = home.appendingPathComponent(name)
            guard !known.contains(url.standardizedFileURL.path), let provider = Self.detectProvider(at: url) else { continue }
            guard name.hasPrefix(".claude") || name.hasPrefix(".codex") else { continue }
            accounts.append(AccountConfig(provider: provider, path: Self.shortPath(url)))
        }
    }

    func addFolder(_ url: URL) -> Bool {
        guard let provider = Self.detectProvider(at: url),
              !accounts.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return false }
        removedFolders.remove(url.standardizedFileURL.path)
        accounts.append(AccountConfig(provider: provider, path: Self.shortPath(url)))
        Task { await refresh() }
        return true
    }

    /// "~/.claude" for folders in the user's home.
    private static func shortPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        return url.path.hasPrefix(home) ? "~/" + url.path.dropFirst(home.count) : url.path
    }

    func displayName(_ account: AccountConfig) -> String {
        snapshots[account.id]?.email ?? account.path
    }

    static func detectProvider(at url: URL) -> Provider? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let has = { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
        if has("auth.json") || has("config.toml") { return .codex }
        if has("projects") || has("settings.json") || has(".claude.json") { return .claude }
        return nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: DefaultsKey.accounts)
        }
    }
}
