import Foundation

/// Codex account in a home folder (`~/.codex` or any `CODEX_HOME`).
enum CodexFetcher {
    private static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    static func fetch(_ account: AccountConfig) async -> AccountSnapshot {
        let dir = account.url
        var snap = AccountSnapshot()
        let latestSession = Support.newestJSONL(in: dir.appendingPathComponent("sessions"))
        let lines = latestSession.map { Support.tailJSONLines(of: $0) } ?? []
        snap.model = lines.lazy.compactMap { line -> String? in
            guard line["type"] as? String == "turn_context" else { return nil }
            return (line["payload"] as? [String: Any])?["model"] as? String
        }.first

        let tokens = Support.readJSON(dir.appendingPathComponent("auth.json"))?["tokens"] as? [String: Any]
        if let idToken = tokens?["id_token"] as? String, let claims = Support.decodeJWT(idToken) {
            snap.email = claims["email"] as? String
            let auth = claims["https://api.openai.com/auth"] as? [String: Any]
            snap.plan = (auth?["chatgpt_plan_type"] as? String).map(Support.planName)
        }

        if let token = tokens?["access_token"] as? String {
            var headers = ["Authorization": "Bearer \(token)", "User-Agent": "codex-cli", "Accept": "application/json"]
            if let accountID = tokens?["account_id"] as? String { headers["ChatGPT-Account-Id"] = accountID }
            do {
                let json = try await Support.httpGET(usageURL, headers: headers)
                guard looksLikeUsage(json) else {
                    Support.log("codex usage: unknown format, keys \(json.keys.sorted())")
                    throw FetchError.unknownFormat(keys: json.keys.sorted())
                }
                apply(json, to: &snap)
                snap.updatedAt = Date()
                snap.usageEvents = await Backfill.codex(dir: dir)
                if !snap.windows.isEmpty { return snap }
            } catch {
                snap.problem = problem(error, token: token, now: Date())
            }
        } else {
            snap.problem = .notSignedIn
        }

        // Offline fallback: last `rate_limits` the CLI logged.
        if let logged = loggedWindows(lines) {
            snap.windows = logged.windows
            snap.updatedAt = logged.date
            snap.isFromLog = true
            snap.note = tr("datos del último log", "data from the last log")
            // Old numbers are fine to show; only what the user has to fix is still worth telling.
            if snap.problem?.needsUser != true { snap.problem = nil }
        }
        return snap
    }

    /// A refused token that was past its date only needs Codex to renew it; refused before that, the
    /// session itself is gone. Glance never renews it: that would sign Codex out.
    static func problem(_ error: Error, token: String, now: Date) -> AccountProblem {
        let problem = AccountProblem(error)
        guard problem == .tokenRejected, let exp = Support.double(Support.decodeJWT(token)?["exp"]) else { return problem }
        let expiry = Date(timeIntervalSince1970: exp)
        return expiry <= now ? .accessExpired(expiry) : problem
    }

    /// The response still has the `rate_limit` block Glance reads.
    static func looksLikeUsage(_ json: [String: Any]) -> Bool {
        json["rate_limit"] is [String: Any]
    }

    /// Reads a `wham/usage` response into the snapshot: plan, email, limits, reset credits and credits.
    /// Separate from the network call so it's tested against saved responses.
    static func apply(_ json: [String: Any], to snap: inout AccountSnapshot) {
        if let plan = json["plan_type"] as? String { snap.plan = Support.planName(plan) }
        if let email = json["email"] as? String { snap.email = email }
        let limits = json["rate_limit"] as? [String: Any]
        // Per-person credit limit on business plans, else the account's credit balance.
        if let limit = (json["spend_control"] as? [String: Any])?["individual_limit"] as? [String: Any] {
            snap.extraCredits = ExtraCredits(enabled: true,
                                             used: Double(limit["used"] as? String ?? "") ?? Support.double(limit["used"]) ?? 0,
                                             limit: Double(limit["limit"] as? String ?? "") ?? Support.double(limit["limit"]),
                                             currency: nil,
                                             percent: Support.double(limit["used_percent"]))
        } else if let credits = json["credits"] as? [String: Any] {
            let balance = Double(credits["balance"] as? String ?? "") ?? Support.double(credits["balance"])
            snap.extraCredits = ExtraCredits(enabled: credits["has_credits"] as? Bool ?? false,
                                             used: balance ?? 0, limit: nil, currency: nil, percent: nil)
        }
        if let resets = json["rate_limit_reset_credits"] as? [String: Any] {
            snap.resetCredits = (resets["available_count"] as? NSNumber)?.intValue
            snap.usableResetCredits = (resets["applicable_available_count"] as? NSNumber)?.intValue
        }
        snap.windows = [("primary_window", 18_000.0), ("secondary_window", 604_800.0)].compactMap { key, usual in
            guard let w = limits?[key] as? [String: Any], let used = Support.double(w["used_percent"]) else { return nil }
            let seconds = Support.double(w["limit_window_seconds"])
            // An unused window always reports a full window left ("resets in 5 h" from now).
            let resetAfter = Support.double(w["reset_after_seconds"])
            let notStarted = used == 0 && resetAfter != nil && seconds != nil && resetAfter! >= seconds! - 60
            let limit = limit(forSeconds: seconds ?? usual)
            return UsageWindow(id: limit.id, label: limit.label,
                               usedPercent: used,
                               resetsAt: Support.double(w["reset_at"]).map { Date(timeIntervalSince1970: $0) },
                               notStarted: notStarted,
                               windowSeconds: seconds)
        }
    }

    private static func loggedWindows(_ lines: [[String: Any]]) -> (windows: [UsageWindow], date: Date?)? {
        for line in lines {
            guard let payload = line["payload"] as? [String: Any],
                  let limits = payload["rate_limits"] as? [String: Any] else { continue }
            let windows: [UsageWindow] = ["primary", "secondary"].compactMap { key in
                guard let w = limits[key] as? [String: Any], var used = Support.double(w["used_percent"]) else { return nil }
                let reset = Support.double(w["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                let rolledOver = reset.map { $0 < Date() } ?? false
                if rolledOver { used = 0 }
                let minutes = Support.double(w["window_minutes"]) ?? 0
                let limit = limit(forSeconds: minutes * 60)
                return UsageWindow(id: limit.id, label: limit.label, usedPercent: used, resetsAt: reset,
                                   notStarted: rolledOver, windowSeconds: minutes > 0 ? minutes * 60 : nil)
            }
            if !windows.isEmpty { return (windows, Support.parseISODate(line["timestamp"])) }
        }
        return nil
    }

    private static func limit(forSeconds seconds: Double) -> (id: String, label: String) {
        let hours = Int((seconds / 3600).rounded())
        let id = "\(hours)h"
        switch hours {
        case 5: return (UsageWindow.fiveHourID, UsageWindow.fiveHourLabel)
        case 168: return (UsageWindow.weekID, UsageWindow.weekLabel)
        case 1: return (id, tr("1 hora", "1 hour"))
        case ..<24: return (id, tr("\(hours) horas", "\(hours) hours"))
        default: return (id, "\(Int((seconds / 86_400).rounded())) d")
        }
    }
}
