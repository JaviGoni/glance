import Foundation
import Testing
@testable import Glance

/// `data/prices.json`, which everyone's Glance downloads: these run with every push.
struct PriceTableTests {
    private func table(updated: String = "2026-12-23", models: String = #""claude-opus-5": {"input": 5, "output": 25, "cacheRead": 0.5}"#) -> PriceTable? {
        PriceTable(data: Data(#"{"updated": "\#(updated)", "models": {\#(models)}}"#.utf8))
    }

    @Test func repositoryFileIsValid() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../data/prices.json").standardizedFileURL
        let table = try #require(PriceTable(data: Data(contentsOf: file)), "data/prices.json has a mistake: Glance would ignore it")
        #expect(table.price(for: "claude-opus-5-6")?.input == 4)
        #expect(table.longPrompt(for: "claude-haiku-5-5") == .init(over: 100_000, multiplier: 5))
        #expect(try Date(table.updated, strategy: .iso8601.year().month().day()) < Date().addingTimeInterval(2 * 86_400)) // not a future date
    }

    @Test func anyMistakeDiscardsTheFile() {
        #expect(table() != nil)
        #expect(PriceTable(data: Data("404: Not Found".utf8)) == nil)
        #expect(table(updated: "23/12/2026") == nil)
        #expect(table(models: "") == nil)
        #expect(table(models: #""gpt-6": {"input": 5, "output": 25, "cacheRead": 0.5}"#) == nil)
        #expect(table(models: #""claude-a": {"input": 5, "output": 25}"#) == nil)
        #expect(table(models: #""claude-a": {"input": "5", "output": 25, "cacheRead": 0.5}"#) == nil)
        #expect(table(models: #""claude-a": {"input": 5000, "output": 25, "cacheRead": 0.5}"#) == nil)
        #expect(table(models: #""claude-a": {"input": -5, "output": 25, "cacheRead": 0.5}"#) == nil)
        #expect(table(models: #""claude-a": {"input": 5, "output": 25, "cacheRead": 50}"#) == nil)
        #expect(table(models: #""claude-a": {"input": 5, "output": 25, "cacheRead": 0.5, "longPrompt": {"over": 100000}}"#) == nil)
    }

    @Test func unlistedVersionsHaveNoPrice() throws {
        let table = try #require(table())
        for model in ["claude-opus-5", "claude-opus-5-20260401", "claude-opus-5-latest", "claude-opus-5[1m]", "claude-opus-5@20260401"] {
            #expect(table.price(for: model) != nil, "\(model)")
        }
        for model in ["claude-opus-5-7", "claude-opus-5-7-20270101", "claude-opus-50", "claude-opus-6"] {
            #expect(table.price(for: model) == nil, "\(model)")
        }
    }

    @Test func mostRecentTableWins() throws {
        let old = try #require(table(updated: "2026-12-01")), new = try #require(table(updated: "2027-01-10"))
        #expect(ClaudePrices.newest(new, old).updated == "2027-01-10")
        #expect(ClaudePrices.newest(old, new).updated == "2027-01-10") // the app is newer than the last download
        #expect(ClaudePrices.newest(nil, old).updated == "2026-12-01")
        #expect(ClaudePrices.newest(nil, nil) == .empty)
    }
}
