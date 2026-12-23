import Foundation

/// Claude Code account in a config folder (`~/.claude` or any `CLAUDE_CONFIG_DIR`).
enum ClaudeFetcher {
    private static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// Claude Code's public OAuth client and token endpoints (newest first).
    private static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    private static let tokenURLs = [
        URL(string: "https://platform.claude.com/v1/oauth/token")!,
        URL(string: "https://console.anthropic.com/v1/oauth/token")!,
    ]

    /// A set of Claude Code OAuth credentials plus where they live.
    /// `service`/`fileURL` point at the CLI's copy; `ownURL` is Glance's private copy.
    struct StoredCredentials {
        var service: String?
        var fileURL: URL?
        var ownURL: URL
        var root: [String: Any]
        /// The CLI's refresh token, when it has a copy: renewing the same one signs the CLI out unless
        /// the new one is written back.
        var cliRefreshToken: String?
        /// Glance's copy won over the CLI's (for the log).
        var isOwnCopy = false
        var oauth: [String: Any] {
            get { root["claudeAiOauth"] as? [String: Any] ?? [:] }
            set { root["claudeAiOauth"] = newValue }
        }
        var expiresAt: Double { Support.double(oauth["expiresAt"]) ?? 0 }
        var refreshToken: String? { (oauth["refreshToken"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        /// When the whole session ends (about 30 days after /login): from then on it can't be renewed.
        var sessionEndsAt: Date? {
            Support.double(oauth["refreshTokenExpiresAt"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        }
        var isExpired: Bool { Date(timeIntervalSince1970: expiresAt / 1000) < Date().addingTimeInterval(60) }
    }

    private enum RefreshError: Error {
        case noRefreshToken, rejected(Int?), saveFailed
        /// The renewed session couldn't be given back to Claude Code, which would lose it: let it renew.
        case leaveToCLI
        /// The Keychain didn't answer, so what Claude Code has now is unknown.
        case keychainUnavailable
    }

    /// Sessions the server refused to renew, so they aren't tried again every few minutes. A new
    /// /login brings another refresh token, which isn't here. In memory only, as hashes.
    private actor RejectedSessions {
        static let shared = RejectedSessions()
        private(set) var ids: Set<String> = []
        func insert(_ id: String) { ids.insert(id) }
        func clear() { ids = [] }
    }

    static func sessionID(_ refreshToken: String) -> String { Support.sha256Prefix(refreshToken, length: 16) }

    /// `force` (the user asked for it) also tries sessions that were rejected before.
    static func fetch(_ account: AccountConfig, force: Bool = false) async -> AccountSnapshot {
        if force { await RejectedSessions.shared.clear() }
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

        let (candidates, keychainFailed) = await credentials(for: account)
        guard !candidates.isEmpty else {
            snap.problem = keychainFailed ? .keychainUnavailable : .notSignedIn
            return snap
        }
        guard var creds = freshest(candidates, rejected: await RejectedSessions.shared.ids) else {
            // Already rejected: wait for a new /login.
            snap.problem = keychainFailed ? .keychainUnavailable : .sessionExpired
            return snap
        }
        Support.log("claude \(account.path): using \(creds.isOwnCopy ? "glance" : "cli") credentials, expires \(Date(timeIntervalSince1970: creds.expiresAt / 1000))")
        if let sub = creds.oauth["subscriptionType"] as? String { snap.plan = Support.planName(sub) }

        do {
            if creds.isExpired { try await refresh(&creds, keychainFailed: keychainFailed) }
            do {
                (snap.windows, snap.breakdown, snap.extraCredits) = try await usage(token: creds.oauth["accessToken"] as? String)
            } catch FetchError.http(401) {
                // Revoked before its expiry date: renew once and retry.
                Support.log("claude \(account.path): usage 401, refreshing")
                try await refresh(&creds, keychainFailed: keychainFailed)
                (snap.windows, snap.breakdown, snap.extraCredits) = try await usage(token: creds.oauth["accessToken"] as? String)
            }
            snap.updatedAt = Date()
            snap.sessionEndsAt = creds.sessionEndsAt
            snap.usageEvents = await Backfill.claude(dir: dir, week: snap.windows.first { $0.label == UsageWindow.weekLabel })
            Support.log("claude \(account.path): usage ok \(snap.windows.map { "\($0.label)=\(Int($0.usedPercent))" }.joined(separator: " "))")
        } catch {
            switch error {
            case RefreshError.saveFailed: snap.problem = .tokenNotSaved
            case RefreshError.leaveToCLI: snap.problem = .accessExpired(Date(timeIntervalSince1970: creds.expiresAt / 1000))
            case RefreshError.keychainUnavailable: snap.problem = .keychainUnavailable
            case is RefreshError: snap.problem = .sessionExpired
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

    /// Exchanges the refresh token for a new pair. Refresh tokens rotate, so the new pair is always
    /// saved to Glance's own copy first; writing it back for the CLI is best effort.
    private static func refresh(_ creds: inout StoredCredentials, keychainFailed: Bool) async throws {
        guard let refreshToken = creds.refreshToken else { throw RefreshError.noRefreshToken }
        if keychainFailed { throw RefreshError.keychainUnavailable }
        // Checked before renewing: afterwards Claude Code's own copy is already useless.
        if let service = creds.service, creds.cliRefreshToken == refreshToken, await !canWriteBack(service: service) {
            Support.log("claude refresh left to the CLI: its Keychain item is too long to update")
            throw RefreshError.leaveToCLI
        }
        let body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        var response: [String: Any]?
        for url in tokenURLs {
            do {
                response = try await Support.httpPOSTJSON(url, body: body)
                Support.log("claude refresh ok via \(url.host ?? "")")
                break
            } catch FetchError.http(let code) where (400...403).contains(code) {
                Support.log("claude refresh rejected \(code) by \(url.host ?? "")")
                // 403 can also come from a proxy or firewall, so that one is tried again.
                if code == 400 || code == 401 { await RejectedSessions.shared.insert(sessionID(refreshToken)) }
                throw RefreshError.rejected(code) // the token itself is bad; another endpoint won't help
            } catch {
                Support.log("claude refresh failed via \(url.host ?? ""): \(error)")
                continue
            }
        }
        guard let response, let access = response["access_token"] as? String else { throw RefreshError.rejected(nil) }

        var oauth = creds.oauth
        oauth["accessToken"] = access
        if let newRefresh = response["refresh_token"] as? String { oauth["refreshToken"] = newRefresh }
        if let expiresIn = Support.double(response["expires_in"]) {
            oauth["expiresAt"] = Int64((Date().timeIntervalSince1970 + expiresIn) * 1000)
        }
        if let sessionLeft = Support.double(response["refresh_token_expires_in"]) {
            oauth["refreshTokenExpiresAt"] = Int64((Date().timeIntervalSince1970 + sessionLeft) * 1000)
        }
        if let scope = response["scope"] as? String { oauth["scopes"] = scope.split(separator: " ").map(String.init) }
        creds.oauth = oauth
        try await save(creds)
    }

    private static func save(_ creds: StoredCredentials) async throws {
        let data = try JSONSerialization.data(withJSONObject: ["claudeAiOauth": creds.oauth])
        do {
            try Support.writePrivate(data, to: creds.ownURL)
        } catch {
            Support.log("claude own copy save failed: \(error)")
            throw RefreshError.saveFailed
        }
        // Keep the CLI in sync when possible; Glance no longer depends on it.
        if let service = creds.service {
            do {
                guard let previous = try await Keychain.read(service: service),
                      let password = updatedCLI(previous, with: creds.oauth) else {
                    Support.log("claude CLI keychain write-back not needed")
                    return
                }
                let account = await Keychain.account(service: service) ?? NSUserName()
                try await Keychain.write(service: service, account: account, password: password, previous: previous)
                Support.log("claude CLI keychain write-back ok")
            } catch {
                Support.log("claude CLI keychain write-back failed: \(error)")
            }
        } else if let url = creds.fileURL, let previous = try? String(contentsOf: url, encoding: .utf8),
                  let updated = updatedCLI(previous, with: creds.oauth) {
            try? Support.writePrivate(Data(updated.utf8), to: url)
        }
    }

    /// Claude Code's credentials as they are now, with only the session replaced: the same item also
    /// holds other things, such as the sign-ins of its MCP connectors. Nil when it can't be read or
    /// the CLI already has a session that lasts longer (it renewed or signed in meanwhile).
    static func updatedCLI(_ current: String, with oauth: [String: Any]) -> String? {
        guard var root = (try? JSONSerialization.jsonObject(with: Data(current.utf8))) as? [String: Any],
              let session = root["claudeAiOauth"] as? [String: Any],
              (Support.double(session["expiresAt"]) ?? 0) < (Support.double(oauth["expiresAt"]) ?? 0) else { return nil }
        root["claudeAiOauth"] = session.merging(oauth) { _, new in new }
        return (try? JSONSerialization.data(withJSONObject: root, options: .withoutEscapingSlashes)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Whether a renewed session would fit in the CLI's Keychain item (with room for longer tokens).
    private static func canWriteBack(service: String) async -> Bool {
        guard let current = try? await Keychain.read(service: service),
              let json = (try? JSONSerialization.jsonObject(with: Data(current.utf8))) as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: json, options: .withoutEscapingSlashes) else { return false }
        let padded = String(decoding: data, as: UTF8.self) + String(repeating: " ", count: 200)
        return Keychain.writeCommand(service: service, account: NSUserName(), password: padded) != nil
    }

    /// The copy that lasts longest, leaving out sessions the server already refused to renew.
    /// Nil when none is left.
    static func freshest(_ candidates: [StoredCredentials], rejected: Set<String>) -> StoredCredentials? {
        let usable = candidates.filter { candidate in
            candidate.refreshToken.map { !rejected.contains(sessionID($0)) } ?? !candidate.isExpired
        }
        guard var best = usable.max(by: { $0.expiresAt < $1.expiresAt }) else { return nil }
        best.isOwnCopy = best.service == nil && best.fileURL == nil
        // Remember where the CLI copy lives even when Glance's own copy wins, for write-back.
        if let cli = candidates.first(where: { $0.service != nil || $0.fileURL != nil }) {
            best.service = cli.service
            best.fileURL = cli.fileURL
            best.cliRefreshToken = cli.refreshToken
        }
        return best
    }

    /// Every copy of the account's session: Claude Code's (Keychain item, hashed suffix for custom
    /// config dirs, or `.credentials.json`) and Glance's private one. `keychainFailed` tells a Keychain
    /// that didn't answer from one without the item.
    private static func credentials(for account: AccountConfig) async -> (found: [StoredCredentials], keychainFailed: Bool) {
        let ownURL = Support.privateFile("claude-\(Support.sha256Prefix(account.url.path, length: 12)).json")
        var candidates: [StoredCredentials] = []

        if let json = Support.readJSON(ownURL), json["claudeAiOauth"] is [String: Any] {
            candidates.append(StoredCredentials(ownURL: ownURL, root: json))
        }
        var services = ["Claude Code-credentials"]
        if !account.isDefaultFolder {
            let path = account.url.path
            services = ["Claude Code-credentials-\(Support.sha256Prefix(path))",
                        "Claude Code-credentials-\(Support.sha256Prefix(path + "/"))"]
        }
        var foundCLI = false, keychainFailed = false
        for service in services {
            let secret: String?
            do {
                secret = try await Keychain.read(service: service)
            } catch {
                Support.log("claude \(account.path): keychain read failed: \(error)")
                keychainFailed = true
                break
            }
            if let raw = secret,
               let json = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
               json["claudeAiOauth"] is [String: Any] {
                candidates.append(StoredCredentials(service: service, ownURL: ownURL, root: json))
                foundCLI = true
                break
            }
        }
        let file = account.url.appendingPathComponent(".credentials.json")
        if !foundCLI, let json = Support.readJSON(file), json["claudeAiOauth"] is [String: Any] {
            candidates.append(StoredCredentials(fileURL: file, ownURL: ownURL, root: json))
            keychainFailed = false
        }

        return (candidates, keychainFailed)
    }

    private static let windowLabels: [(String, String)] = [
        ("five_hour", UsageWindow.fiveHourLabel),
        ("seven_day", UsageWindow.weekLabel),
        ("seven_day_opus", tr("Semana Opus", "Opus week")),
        ("seven_day_sonnet", tr("Semana Sonnet", "Sonnet week")),
    ]

    static func windows(from json: [String: Any]) -> [UsageWindow] {
        var result: [UsageWindow] = []
        var seen = Set<String>()
        func add(_ key: String, _ label: String) {
            guard let w = json[key] as? [String: Any], let used = Support.double(w["utilization"]) else { return }
            seen.insert(key)
            let reset = Support.parseISODate(w["resets_at"])
            // Claude omits the reset time until the window's first message.
            result.append(UsageWindow(label: label, usedPercent: used, resetsAt: reset, notStarted: used == 0 && reset == nil,
                                      windowSeconds: key.hasPrefix("five_hour") ? 18_000 : 604_800))
        }
        windowLabels.forEach(add)
        // Other weekly/hourly windows the API adds later (e.g. per-model pools); skip internal codenames.
        for key in json.keys.sorted() where !seen.contains(key) && (key.hasPrefix("seven_day") || key.hasPrefix("five_hour")) {
            add(key, key.replacingOccurrences(of: "_", with: " ").capitalized)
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
