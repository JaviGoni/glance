import Foundation
import Testing
@testable import Glance

/// What the updater and the price list do when the network fails or answers nonsense.
@MainActor
struct NetworkFailureTests {
    private actor Answers<T: Sendable> {
        private var list: [Result<T, Error>]
        private(set) var asked = 0
        init(_ list: [Result<T, Error>]) { self.list = list }
        func next() throws -> T {
            asked += 1
            return try (list.count > 1 ? list.removeFirst() : list[0]).get()
        }
    }

    private func release(_ build: Int) throws -> UpdateRelease {
        let name = "Glance-0.9-\(build).zip"
        return try #require(UpdateRelease(json: ["assets": [["name": name, "size": 1, "digest": "sha256:" + String(repeating: "a", count: 64),
            "browser_download_url": "https://github.com/JaviGoni/glance/releases/download/v/\(name)"]]]))
    }

    @Test func theDailyCheckFailsQuietly() async {
        let updater = Updater { throw URLError(.notConnectedToInternet) }
        await updater.check(silent: true)
        #expect(updater.phase == .idle)
        #expect(updater.lastCheck == nil) // so it tries again within the hour
        await updater.check()
        guard case .failed = updater.phase else { Issue.record("the user asked, so it must say it failed"); return }
    }

    @Test func aFailedCheckKeepsTheVersionAlreadyFound() async throws {
        let answers = Answers<UpdateRelease?>([.success(try release(900)), .failure(URLError(.timedOut))])
        let updater = Updater { try await answers.next() }
        var announced: [Int] = []
        updater.onNewVersion = { announced.append($0.build) }
        await updater.check(silent: true)
        await updater.check(silent: true)
        #expect(updater.available?.build == 900)
        #expect(announced == [900])
    }

    @Test func noReleaseMeansNoUpdate() async {
        let updater = Updater { nil }
        await updater.check()
        #expect(updater.available == nil)
        #expect(updater.phase == .idle)
        #expect(updater.lastCheck != nil)
    }

    @Test func pricesAreAskedForAgainAfterAFailure() async {
        let answers = Answers<Data>([.failure(URLError(.notConnectedToInternet)), .success(Data("<html>".utf8))])
        let feed = PriceFeed { try await answers.next() }
        let before = feed.table
        await feed.refreshIfDue()
        await feed.refreshIfDue() // answers, but it isn't a price list
        #expect(await answers.asked == 2)
        await feed.refreshIfDue() // not again until tomorrow
        #expect(await answers.asked == 2)
        #expect(feed.table == before)
    }
}
