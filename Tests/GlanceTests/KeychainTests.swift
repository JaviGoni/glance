import Foundation
import Testing
@testable import Glance

/// Giving a renewed session back to Claude Code without breaking what it keeps in the same item.
struct KeychainTests {
    private func session(_ token: String, expires: Double) -> [String: Any] {
        ["accessToken": token, "refreshToken": "r-\(token)", "expiresAt": expires]
    }

    private func text(_ root: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
    }

    private func json(_ text: String?) throws -> [String: Any] {
        let data = Data(try #require(text).utf8)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func onlyTheSessionIsReplaced() throws {
        var old = session("old", expires: 1000)
        old["subscriptionType"] = "max"
        let current = try text(["claudeAiOauth": old, "mcpOAuth": ["linear": ["accessToken": "keep/me"]]])
        let root = try json(ClaudeSession.updatedCLI(current, with: session("new", expires: 2000)))
        let saved = try #require(root["claudeAiOauth"] as? [String: Any])
        #expect(saved["accessToken"] as? String == "new")
        #expect(saved["subscriptionType"] as? String == "max")
        #expect(((root["mcpOAuth"] as? [String: Any])?["linear"] as? [String: Any])?["accessToken"] as? String == "keep/me")
    }

    @Test func aNewerSessionOfTheCLIStays() throws {
        let current = try text(["claudeAiOauth": session("cli", expires: 3000)])
        #expect(ClaudeSession.updatedCLI(current, with: session("glance", expires: 2000)) == nil)
        #expect(ClaudeSession.updatedCLI("not json", with: session("glance", expires: 2000)) == nil)
    }

    @Test func tooLongIsNeverSent() {
        #expect(Keychain.writeCommand(service: "s", account: "a", password: String(repeating: "x", count: 3000)) != nil)
        #expect(Keychain.writeCommand(service: "s", account: "a", password: String(repeating: "x", count: 4000)) == nil)
        #expect(Keychain.writeCommand(service: "s", account: "a", password: "two\nlines") == nil) // would run as another command
        #expect(Keychain.writeCommand(service: "s", account: "a", password: #"{"a":"\"}"#)?.hasSuffix(#"-w "{\"a\":\"\\\"}""#) == true)
    }

    @Test func aToolThatNeverAnswersIsStopped() async {
        let start = Date()
        let result = await Keychain.run(["20"], tool: "/bin/sleep", timeout: 0.3)
        #expect(result.status == -1)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func longOutputDoesNotBlock() async {
        let result = await Keychain.run(["-c", "head -c 300000 /dev/zero | tr '\\0' a"], tool: "/bin/sh", timeout: 10)
        #expect(result.status == 0)
        #expect(result.output.count == 300_000)
    }

    @Test func keychainProblemWaitsAndDoesNotAskToSignIn() {
        #expect(!AccountProblem.keychainUnavailable.needsUser)
        #expect(AccountProblem.keychainUnavailable.retryDelay(failures: 1) == 900)
    }
}
