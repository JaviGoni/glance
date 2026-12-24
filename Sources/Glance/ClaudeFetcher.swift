import Foundation

/// Usage of a Claude Code account in a config folder (`~/.claude` or any `CLAUDE_CONFIG_DIR`).
/// Its sign-in is in `ClaudeSession`.
enum ClaudeFetcher {
    private static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// `force` (the user asked for it) also tries sessions that were rejected before.
    static func fetch(_ account: AccountConfig, force: Bool = false) async -> AccountSnapshot {
        if force { await ClaudeSession.forgetRejected() }
        let dir = account.url
        var snap = AccountSnapshot()

        // Identity: ~/.claude.json for the default folder, <dir>/.claude.json for custom ones.
        let profileURL = account.isDefaultFolder
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
            : dir.appendingPathComponent(".claude.json")
        if let oauth = Support.readJSON(profileURL)?["oauthAccount"] as? [String: Any] {
            snap.email = oauth["emailAddress"] as? String
            if let org = oauth["organizationName"] as? String, !org.isEmpty, !org.contains("@") {
                snap.plan = org
            }
        }
        snap.model = lastModel(in: dir.appendingPathComponent("projects"))

        let (candidates, keychainFailed) = await ClaudeSession.credentials(for: account)
        guard !candidates.isEmpty else {
            snap.problem = keychainFailed ? .keychainUnavailable : .notSignedIn
            return snap
        }
        guard var creds = await ClaudeSession.freshest(candidates) else {
            // Already rejected: wait for a new /login.
            snap.problem = keychainFailed ? .keychainUnavailable : .sessionExpired
            return snap
        }
        Support.log("claude \(account.path): using \(creds.isOwnCopy ? "glance" : "cli") credentials, expires \(Date(timeIntervalSince1970: creds.expiresAt / 1000))")
        if let sub = creds.oauth["subscriptionType"] as? String { snap.plan = Support.planName(sub) }

        do {
            if creds.isExpired { try await ClaudeSession.refresh(&creds, keychainFailed: keychainFailed) }
            do {
                (snap.windows, snap.breakdown, snap.extraCredits) = try await usage(token: creds.oauth["accessToken"] as? String)
            } catch FetchError.http(401) {
                // Revoked before its expiry date: renew once and retry.
                Support.log("claude \(account.path): usage 401, refreshing")
                try await ClaudeSession.refresh(&creds, keychainFailed: keychainFailed)
                (snap.windows, snap.breakdown, snap.extraCredits) = try await usage(token: creds.oauth["accessToken"] as? String)
            }
            snap.updatedAt = Date()
            snap.sessionEndsAt = creds.sessionEndsAt
            snap.usageEvents = await Backfill.claude(dir: dir, week: snap.windows.first { $0.isWeek })
            Support.log("claude \(account.path): usage ok \(snap.windows.map { "\($0.id)=\(Int($0.usedPercent))" }.joined(separator: " "))")
        } catch {
            switch error {
            case ClaudeSession.RefreshError.saveFailed: snap.problem = .tokenNotSaved
            case ClaudeSession.RefreshError.leaveToCLI: snap.problem = .accessExpired(Date(timeIntervalSince1970: creds.expiresAt / 1000))
            case ClaudeSession.RefreshError.keychainUnavailable: snap.problem = .keychainUnavailable
            case is ClaudeSession.RefreshError: snap.problem = .sessionExpired
            default: snap.problem = AccountProblem(error)
            }
            Support.log("claude \(account.path): error \(error)")
        }
        return snap
    }

    private static func usage(token: String?) async throws -> (windows: [UsageWindow], breakdown: [(name: String, percent: Double)], extra: ExtraCredits?) {
        guard let token else { throw FetchError.http(401) }
        let json = try await Support.httpGET(usageURL, headers: [
            "Authorization": "Bearer \(token)",
            "anthropic-beta": "oauth-2025-04-20",
            "Accept": "application/json",
        ])
        guard looksLikeUsage(json) else {
            Support.log("claude usage: unknown format, keys \(json.keys.sorted())")
            throw FetchError.unknownFormat(keys: json.keys.sorted())
        }
        return parse(json)
    }

    /// The response still has the limits Glance reads (either may be null, but the keys exist).
    static func looksLikeUsage(_ json: [String: Any]) -> Bool {
        json.keys.contains("five_hour") || json.keys.contains("seven_day")
    }

    /// Reads an `oauth/usage` response: limits, weekly breakdown and extra credits. Separate from
    /// the network call so it's tested against saved responses.
    static func parse(_ json: [String: Any]) -> (windows: [UsageWindow], breakdown: [(name: String, percent: Double)], extra: ExtraCredits?) {
        let rows = (json["seven_day_breakdown"] as? [String: Any])?["rows"] as? [[String: Any]] ?? []
        let breakdown = rows.compactMap { row -> (name: String, percent: Double)? in
            guard let name = row["display_name"] as? String, let percent = Support.double(row["percent"]) else { return nil }
            return (name, percent)
        }
        return (windows(from: json), breakdown, extraCredits(from: json["spend"] as? [String: Any]))
    }

    /// `spend`: {enabled, used: {amount_minor, currency, exponent}, limit: {…} | null, percent}.
    private static func extraCredits(from spend: [String: Any]?) -> ExtraCredits? {
        guard let spend else { return nil }
        func amount(_ value: Any?) -> (Double, String)? {
            guard let money = value as? [String: Any], let minor = Support.double(money["amount_minor"]) else { return nil }
            let exponent = Support.double(money["exponent"]) ?? 2
            return (minor / pow(10, exponent), money["currency"] as? String ?? "USD")
        }
        let used = amount(spend["used"])
        return ExtraCredits(enabled: spend["enabled"] as? Bool ?? false,
                            used: used?.0 ?? 0,
                            limit: amount(spend["limit"])?.0,
                            currency: used?.1 ?? "USD",
                            percent: Support.double(spend["percent"]))
    }

    private static let knownWindows: [(key: String, id: String, label: String)] = [
        ("five_hour", UsageWindow.fiveHourID, UsageWindow.fiveHourLabel),
        ("seven_day", UsageWindow.weekID, UsageWindow.weekLabel),
        ("seven_day_opus", "seven_day_opus", tr("Semana Opus", "Opus week")),
        ("seven_day_sonnet", "seven_day_sonnet", tr("Semana Sonnet", "Sonnet week")),
    ]

    static func windows(from json: [String: Any]) -> [UsageWindow] {
        var result: [UsageWindow] = []
        var seen = Set<String>()
        func add(_ key: String, id: String, label: String) {
            guard let w = json[key] as? [String: Any], let used = Support.double(w["utilization"]) else { return }
            seen.insert(key)
            let reset = Support.parseISODate(w["resets_at"])
            // Claude omits the reset time until the window's first message.
            result.append(UsageWindow(id: id, label: label, usedPercent: used, resetsAt: reset, notStarted: used == 0 && reset == nil,
                                      windowSeconds: key.hasPrefix("five_hour") ? 18_000 : 604_800))
        }
        knownWindows.forEach { add($0.key, id: $0.id, label: $0.label) }
        // Other weekly/hourly windows the API adds later (e.g. per-model pools); skip internal codenames.
        for key in json.keys.sorted() where !seen.contains(key) && (key.hasPrefix("seven_day") || key.hasPrefix("five_hour")) {
            add(key, id: key, label: key.replacingOccurrences(of: "_", with: " ").capitalized)
        }
        return result
    }

    private static func lastModel(in projects: URL) -> String? {
        guard let file = Support.newestJSONL(in: projects) else { return nil }
        for line in Support.tailJSONLines(of: file) {
            if let message = line["message"] as? [String: Any],
               message["role"] as? String == "assistant",
               let model = message["model"] as? String, !model.hasPrefix("<") {
                return model
            }
        }
        return nil
    }
}
