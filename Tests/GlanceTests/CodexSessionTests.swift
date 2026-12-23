import Foundation
import Testing
@testable import Glance

/// Codex: an access token past its date isn't a lost session.
struct CodexSessionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func token(expiresIn seconds: Double) throws -> String {
        let claims = try JSONSerialization.data(withJSONObject: ["exp": now.timeIntervalSince1970 + seconds])
        let body = claims.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "header.\(body).signature"
    }

    @Test func expiredTokenOnlyNeedsCodexToBeUsed() throws {
        let problem = CodexFetcher.problem(FetchError.http(401), token: try token(expiresIn: -60), now: now)
        #expect(problem == .accessExpired(now.addingTimeInterval(-60)))
        #expect(problem.needsUser && !problem.needsLogin)
        #expect(problem.retryDelay(failures: 1) == nil)
    }

    @Test func tokenRefusedBeforeItsDateNeedsSignIn() throws {
        #expect(CodexFetcher.problem(FetchError.http(401), token: try token(expiresIn: 3600), now: now) == .tokenRejected)
        #expect(CodexFetcher.problem(FetchError.http(401), token: "not-a-jwt", now: now) == .tokenRejected)
    }

    @Test func otherErrorsStayTheSame() throws {
        let expired = try token(expiresIn: -60)
        #expect(CodexFetcher.problem(FetchError.http(429), token: expired, now: now) == .rateLimited)
        #expect(CodexFetcher.problem(URLError(.notConnectedToInternet), token: expired, now: now) == .offline)
    }

    @Test func expiredTokenWaitsThreeDaysToNotify() {
        let problem = AccountProblem.accessExpired(now)
        #expect(!problem.deservesAlert(now: now.addingTimeInterval(2 * 86_400)))
        #expect(problem.deservesAlert(now: now.addingTimeInterval(3 * 86_400)))
        #expect(AccountProblem.tokenRejected.deservesAlert(now: now))
        #expect(!AccountProblem.offline.deservesAlert(now: now))
    }
}
