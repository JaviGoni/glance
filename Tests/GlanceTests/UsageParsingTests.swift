import Foundation
import Testing
@testable import Glance

/// The undocumented usage APIs: if their shape changes, these fail before users see a broken panel.
struct UsageParsingTests {
    @Test func claudeUsageLimits() throws {
        let parsed = ClaudeFetcher.parse(try Fixture.json("claude-usage.json"))
        let labels = parsed.windows.map(\.label)
        #expect(labels == [UsageWindow.fiveHourLabel, UsageWindow.weekLabel]) // internal codenames left out
        #expect(parsed.windows[0].usedPercent == 52)
        #expect(parsed.windows[0].remainingPercent == 48)
        #expect(parsed.windows[0].windowSeconds == 18_000)
        #expect(parsed.windows[1].resetsAt != nil) // fractional-second ISO dates
        #expect(!parsed.windows[0].notStarted)
    }

    @Test func claudeBreakdownAndCredits() throws {
        let parsed = ClaudeFetcher.parse(try Fixture.json("claude-usage.json"))
        #expect(parsed.breakdown.map(\.name) == ["Claude Code", "Chats", "Cowork"])
        #expect(parsed.breakdown.first?.percent == 82)
        let extra = try #require(parsed.extra)
        #expect(extra.enabled)
        #expect(extra.used == 12.5) // amount_minor 1250 with exponent 2
        #expect(extra.limit == 50)
        #expect(extra.currency == "USD")
    }

    @Test func codexUsageWithFiveHourLimit() throws {
        var snap = AccountSnapshot()
        CodexFetcher.apply(try Fixture.json("codex-usage.json"), to: &snap)
        #expect(snap.plan == "Team")
        #expect(snap.email == "persona@example.com")
        #expect(snap.windows.map(\.label) == [UsageWindow.fiveHourLabel, UsageWindow.weekLabel])
        #expect(snap.windows[0].notStarted) // 0 % with a full window left = not started
        #expect(snap.windows[1].usedPercent == 36)
        #expect(snap.resetCredits == 3)
        #expect(snap.usableResetCredits == 1)
        let credits = try #require(snap.extraCredits)
        #expect(credits.currency == nil) // Codex credits, not money
        #expect(credits.used == 0.25)
        #expect(credits.limit == 1)
    }

    /// Plans without a 5-hour limit put the weekly window in "primary" (a colleague's account).
    @Test func codexWeeklyOnlyPlan() throws {
        var snap = AccountSnapshot()
        CodexFetcher.apply(try Fixture.json("codex-usage-weekly-only.json"), to: &snap)
        #expect(snap.windows.map(\.label) == [UsageWindow.weekLabel])
        #expect(snap.windows[0].usedPercent == 64)
        #expect(snap.plan == "Business")
        #expect(snap.extraCredits?.enabled == false)
    }

    @Test(arguments: [
        ("self_serve_business_prolite", "Business"), ("pro", "Pro"), ("team", "Team"),
        ("max_20x", "Max"), ("plus", "Plus"), ("something_new", "Something New"),
    ])
    func planNames(raw: String, expected: String) {
        #expect(Support.planName(raw) == expected)
    }

    /// A response in a format Glance doesn't know is reported as "Glance necesita una actualización".
    @Test func detectsChangedFormat() throws {
        let changed = try Fixture.json("changed-usage.json")
        #expect(!ClaudeFetcher.looksLikeUsage(changed))
        #expect(!CodexFetcher.looksLikeUsage(changed))
        #expect(ClaudeFetcher.looksLikeUsage(try Fixture.json("claude-usage.json")))
        #expect(CodexFetcher.looksLikeUsage(try Fixture.json("codex-usage.json")))
        #expect(AccountProblem(FetchError.unknownFormat(keys: ["usage_v2"])) == .apiChanged)
        #expect(!AccountProblem.apiChanged.needsLogin)
    }

    /// Passing problems wait longer after each failure in a row, up to a cap; others don't retry.
    @Test func retryDelaysGrow() {
        #expect((1...6).map { AccountProblem.offline.retryDelay(failures: $0) } == [30, 60, 120, 240, 300, 300])
        #expect((1...4).map { AccountProblem.rateLimited.retryDelay(failures: $0) } == [300, 600, 1200, 1800])
        #expect(AccountProblem.server(503).retryDelay(failures: 1) == 60)
        #expect(AccountProblem.sessionExpired.retryDelay(failures: 1) == nil) // needs a sign-in, not a retry
        #expect(AccountProblem.apiChanged.retryDelay(failures: 1) == nil)
    }

    @Test func problemsFromErrors() {
        #expect(AccountProblem(FetchError.http(401)) == .tokenRejected)
        #expect(AccountProblem(FetchError.http(403)) == .tokenRejected)
        #expect(AccountProblem(FetchError.http(429)) == .rateLimited)
        #expect(AccountProblem(FetchError.http(500)) == .server(500))
        #expect(AccountProblem(URLError(.notConnectedToInternet)) == .offline)
        #expect(AccountProblem(FetchError.badResponse) == .unexpectedResponse)
        #expect(AccountProblem.tokenRejected.needsLogin)
        #expect(AccountProblem.sessionExpired.needsLogin)
        #expect(!AccountProblem.rateLimited.needsLogin) // passing problems don't ask for a new sign-in
        #expect(!AccountProblem.offline.needsLogin)
    }
}
