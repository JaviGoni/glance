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
}
