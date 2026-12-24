import Foundation
import Testing
@testable import Glance

/// Which copy of Claude's session is used, and when Glance warns that it's about to end.
struct SessionTests {
    private func copy(_ refresh: String, hours: Double, cli: Bool = false) -> ClaudeSession.StoredCredentials {
        let expires = (Date().timeIntervalSince1970 + hours * 3600) * 1000
        return .init(service: cli ? "test" : nil, ownURL: URL(fileURLWithPath: "/dev/null"),
                     root: ["claudeAiOauth": ["refreshToken": refresh, "expiresAt": expires, "refreshTokenExpiresAt": expires]])
    }

    @Test func freshestCopyWins() throws {
        let best = try #require(ClaudeSession.freshest([copy("old", hours: 1), copy("new", hours: 8, cli: true)], rejected: []))
        #expect(best.refreshToken == "new")
        #expect(!best.isOwnCopy)
    }

    @Test func rejectedSessionWaitsForANewLogin() throws {
        let dead: Set = [ClaudeSession.sessionID("dead")]
        // Signed out, the CLI leaves an empty token behind: nothing to try.
        let signedOut = copy("", hours: -5000, cli: true)
        #expect(ClaudeSession.freshest([copy("dead", hours: -1), signedOut], rejected: dead) == nil)
        // After /login the new session is used, and Glance still knows where the CLI keeps it.
        let best = try #require(ClaudeSession.freshest([copy("dead", hours: -1), copy("login", hours: 8, cli: true)], rejected: dead))
        #expect(best.refreshToken == "login")
        #expect(best.service == "test")
    }

    @Test func anotherCopyIsTriedWhenTheFreshestWasRejected() throws {
        let best = try #require(ClaudeSession.freshest([copy("dead", hours: -1), copy("other", hours: -2, cli: true)],
                                                       rejected: [ClaudeSession.sessionID("dead")]))
        #expect(best.refreshToken == "other")
    }

    @Test func sessionEndIsOptional() {
        #expect(copy("a", hours: 2).sessionEndsAt != nil)
        #expect(ClaudeSession.StoredCredentials(ownURL: URL(fileURLWithPath: "/dev/null"), root: [:]).sessionEndsAt == nil)
    }

    @Test func warnsOnceDuringTheLastDay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func warn(_ hours: Double, last: Date? = nil) -> Bool {
            Notifier.shouldWarn(endsAt: now.addingTimeInterval(hours * 3600), lastWarned: last, now: now)
        }
        #expect(!warn(25))
        #expect(warn(23))
        #expect(!warn(-1)) // already over: that's the "lost session" alert
        #expect(!warn(20, last: now.addingTimeInterval(20 * 3600 + 5))) // same session
        #expect(warn(20, last: now.addingTimeInterval(-29 * 86_400))) // the next session warns again
    }
}
