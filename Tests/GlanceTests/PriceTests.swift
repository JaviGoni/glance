import Foundation
import Testing
@testable import Glance

/// Estimated costs, against Anthropic's price page.
struct PriceTests {
    @Test(arguments: [
        ("claude-opus-5-6", 4.0, 20.0, 0.20), ("claude-opus-5-5", 4, 20, 0.20), ("claude-opus-5", 5, 25, 0.5),
        ("claude-opus-4-20250514", 15, 75, 1.5), ("claude-sonnet-5-6", 2, 10, 0.10), ("claude-sonnet-5", 2, 10, 0.20),
        ("claude-sonnet-4-6", 3, 15, 0.3), ("claude-haiku-4-5-20251001", 1, 5, 0.1),
        ("claude-fable-5-2", 8, 40, 0.20), ("claude-fable-5-1", 10, 50, 0.25),
        ("claude-fable-5-20260401", 10, 50, 1), // a date, not version 5.2
    ])
    func listPrices(model: String, input: Double, output: Double, cacheRead: Double) throws {
        let price = try #require(ClaudePrices.forModel(model))
        #expect(price.input == input)
        #expect(price.output == output)
        #expect(price.cacheRead == cacheRead)
    }

    @Test func unknownModelHasNoCost() {
        #expect(ModelTokens(model: "gpt-6-luna", input: 1_000_000).estimatedCost == nil)
    }

    @Test func hourLongCacheWritesCostTwiceTheInput() throws {
        let million = 1_000_000.0
        let short = ModelTokens(model: "claude-opus-5-6", cacheWrite: million)
        let long = ModelTokens(model: "claude-opus-5-6", cacheWrite: million, cacheWrite1h: million)
        let mixed = ModelTokens(model: "claude-opus-5-6", cacheWrite: 2 * million, cacheWrite1h: million)
        #expect(try #require(short.estimatedCost) == 5)
        #expect(try #require(long.estimatedCost) == 8)
        #expect(try #require(mixed.estimatedCost) == 13)
    }

    @Test func cacheDurationIsReadFromTheLog() throws {
        let line = #"{"timestamp":"2026-12-23T10:00:00.000Z","message":{"role":"assistant","id":"m","model":"claude-opus-5-6","usage":{"input_tokens":1,"output_tokens":2,"cache_creation_input_tokens":30,"cache_read_input_tokens":4,"cache_creation":{"ephemeral_5m_input_tokens":10,"ephemeral_1h_input_tokens":20}}}}"#
        let message = try #require(LogParser.claude(Substring(line)))
        #expect(message.cacheWrite == 30)
        #expect(message.cacheWrite1h == 20)
    }

    /// Haiku 5.5: over 100 000 prompt tokens, cache included, the whole request costs five times more.
    @Test func haikuLongPrompts() throws {
        #expect(!ClaudePrices.isLongPrompt(model: "claude-haiku-5-5", prompt: 100_000))
        #expect(ClaudePrices.isLongPrompt(model: "claude-haiku-5-5", prompt: 100_001))
        #expect(!ClaudePrices.isLongPrompt(model: "claude-opus-5-6", prompt: 900_000))

        let million = 1_000_000.0
        var tokens = ModelTokens(model: "claude-haiku-5-5")
        tokens.add(HourTokens(provider: .claude, hour: 0, model: "claude-haiku-5-5", input: million, output: million))
        #expect(abs(try #require(tokens.estimatedCost) - 0.60) < 1e-9)
        tokens.add(HourTokens(provider: .claude, hour: 0, model: "claude-haiku-5-5", input: million, output: million,
                              cacheWrite: 2 * million, cacheRead: million, cacheWrite1h: million, longPrompt: true))
        // Listed: 0.50 input + 2.50 output + 0.625 and 1 cache writes + 0.05 cache read.
        #expect(abs(try #require(tokens.estimatedCost) - (0.60 + 4.675)) < 1e-9)
        #expect(tokens.input == 2 * million)
    }

    /// Two requests in the same hour, one on each side of the limit; and an index saved by an
    /// earlier Glance reads that log again.
    @Test func indexKeepsLongPromptsApart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("glance-tests-\(UUID().uuidString)")
        let file = root.appendingPathComponent("projects/demo/s.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let line = { (id: String, cached: Int) in
            #"{"timestamp":"2026-12-23T10:00:00.000Z","message":{"role":"assistant","id":"\#(id)","model":"claude-haiku-5-5","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":\#(cached)}}}"# + "\n"
        }
        try (line("a", 50_000) + line("b", 150_000)).write(to: file, atomically: true, encoding: .utf8)
        let store = root.appendingPathComponent("index.json")
        let all = Date(timeIntervalSince1970: 0)
        let index = LogIndex(storeURL: store)
        await index.update([(.claude, root)])
        let hours = await index.hourTokens(in: [root], since: all).sorted { $0.cacheRead < $1.cacheRead }
        #expect(hours.map(\.cacheRead) == [50_000, 150_000])
        #expect(hours.map(\.longPrompt) == [nil, true])

        // As saved by an earlier Glance: no limits and everything in one total.
        var old = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store)) as? [String: Any])
        old["version"] = 3
        old["longPromptLimits"] = nil
        var files = try #require(old["files"] as? [String: [String: Any]])
        for (path, state) in files {
            var hours = try #require(state["hours"] as? [String: [String: Any]])
            for key in hours.keys { hours[key]?["longPrompt"] = nil }
            files[path]?["hours"] = hours
        }
        old["files"] = files
        try JSONSerialization.data(withJSONObject: old).write(to: store)
        let reopened = LogIndex(storeURL: store)
        #expect(await reopened.hourTokens(in: [root], since: all).count == 2)
        #expect(await reopened.hourTokens(in: [root], since: all).allSatisfy { $0.longPrompt == nil })
        await reopened.update([(.claude, root)])
        #expect(await reopened.hourTokens(in: [root], since: all).compactMap(\.longPrompt) == [true])
    }
}
