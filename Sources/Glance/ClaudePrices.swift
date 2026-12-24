import Foundation
import Observation
import os

/// Anthropic API list prices per million tokens, from `data/prices.json` in the repository: the
/// copy downloaded last, or the one inside the app if that's more recent. Cache writes cost 1.25×
/// input (5 minutes) or 2× (1 hour). OpenAI models have no entry: Codex shows tokens only.
struct PriceTable: Sendable, Equatable {
    struct Price: Sendable, Equatable { let input, output, cacheRead: Double }
    /// A request with more than `over` input tokens, cache included, costs `multiplier` times more
    /// in everything, output too.
    struct LongPrompt: Sendable, Equatable { let over, multiplier: Double }

    /// Day the prices were checked, "2026-12-23".
    let updated: String
    private let prices: [String: Price]
    private let longPrompts: [String: LongPrompt]

    static let empty = PriceTable()

    private init() {
        updated = ""
        prices = [:]
        longPrompts = [:]
    }

    /// Nil if anything in the file is wrong: half a price list is worse than yesterday's.
    init?(data: Data) {
        guard data.count <= 100_000,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let updated = json["updated"] as? String, updated.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil,
              let models = json["models"] as? [String: [String: Any]], !models.isEmpty else { return nil }
        var prices: [String: Price] = [:]
        var longPrompts: [String: LongPrompt] = [:]
        for (model, entry) in models {
            // The most expensive model so far costs $75; a thousand is a typo.
            guard model.hasPrefix("claude-"),
                  let input = Support.double(entry["input"]), input > 0, input < 1000,
                  let output = Support.double(entry["output"]), output > 0, output < 1000,
                  let cacheRead = Support.double(entry["cacheRead"]), cacheRead >= 0, cacheRead <= input else { return nil }
            prices[model] = Price(input: input, output: output, cacheRead: cacheRead)
            if let rule = entry["longPrompt"] {
                guard let rule = rule as? [String: Any],
                      let over = Support.double(rule["over"]), over > 0,
                      let multiplier = Support.double(rule["multiplier"]), multiplier >= 1, multiplier <= 100 else { return nil }
                longPrompts[model] = LongPrompt(over: over, multiplier: multiplier)
            }
        }
        self.updated = updated
        self.prices = prices
        self.longPrompts = longPrompts
    }

    func price(for model: String) -> Price? { entry(for: model).flatMap { prices[$0] } }
    func longPrompt(for model: String) -> LongPrompt? { entry(for: model).flatMap { longPrompts[$0] } }

    /// Input tokens from which each model with that rule costs more.
    var longPromptLimits: [String: Double] { longPrompts.mapValues(\.over) }

    /// The listed version this model is. It may be followed by a date ("claude-fable-5-20260401") or
    /// a word, but not by another version number: a "claude-opus-5-7" that isn't listed has no known
    /// price, and Opus 5's would be wrong.
    private func entry(for model: String) -> String? {
        prices.keys.first { Self.matches(model, entry: $0) }
    }

    static func matches(_ model: String, entry: String) -> Bool {
        guard model.hasPrefix(entry) else { return false }
        return model.dropFirst(entry.count).wholeMatch(of: /|-\d{8}.*|[^\d-].*|-[^\d].*/) != nil
    }
}

enum ClaudePrices {
    private static let state = OSAllocatedUnfairLock(initialState: newest(cached(), bundled()))

    static var current: PriceTable { state.withLock { $0 } }

    static func forModel(_ model: String) -> PriceTable.Price? { current.price(for: model) }
    static func longPrompt(for model: String) -> PriceTable.LongPrompt? { current.longPrompt(for: model) }

    /// `prompt`: all the input tokens of one request, cache reads and writes included.
    static func isLongPrompt(model: String, prompt: Double) -> Bool {
        longPrompt(for: model).map { prompt > $0.over } ?? false
    }

    /// The downloaded one wins a tie: it can have corrections made the same day.
    static func newest(_ downloaded: PriceTable?, _ bundled: PriceTable?) -> PriceTable {
        guard let downloaded else { return bundled ?? .empty }
        guard let bundled else { return downloaded }
        return downloaded.updated >= bundled.updated ? downloaded : bundled
    }

    private static var cacheFile: URL { Support.privateFile("prices.json") }

    private static func cached() -> PriceTable? {
        // Only the app has downloads; tests use the repository's file.
        guard Bundle.main.url(forResource: "prices", withExtension: "json") != nil else { return nil }
        return (try? Data(contentsOf: cacheFile)).flatMap(PriceTable.init(data:))
    }

    private static func bundled() -> PriceTable? {
        var file = Bundle.main.url(forResource: "prices", withExtension: "json")
        #if DEBUG
        // `swift run` and `swift test` have no app bundle.
        file = file ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../data/prices.json").standardizedFileURL
        #endif
        return file.flatMap { try? Data(contentsOf: $0) }.flatMap(PriceTable.init(data:))
    }

    /// Checks and keeps a downloaded file. False if it isn't valid, and then nothing changes.
    static func use(_ data: Data) -> Bool {
        guard let table = PriceTable(data: data) else { return false }
        try? Support.writePrivate(data, to: cacheFile)
        let chosen = newest(table, bundled())
        state.withLock { $0 = chosen }
        return true
    }
}

/// Downloads the price list once a day.
@MainActor
@Observable
final class PriceFeed {
    static let shared = PriceFeed()
    nonisolated static let url = URL(string: "https://raw.githubusercontent.com/\(UpdateRelease.repository)/main/data/prices.json")!

    /// The table in use, so the costs on screen follow a new download.
    private(set) var table = ClaudePrices.current
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private let download: @Sendable () async throws -> Data

    /// `download` gets the file; tests pass their own.
    init(download: @escaping @Sendable () async throws -> Data = { try await PriceFeed.published() }) {
        self.download = download
    }

    private nonisolated static func published() async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw FetchError.http(status) }
        return data
    }

    /// "23 de diciembre de 2026", or nil without prices.
    var updatedText: String? {
        guard let day = try? Date(table.updated, strategy: .iso8601.year().month().day()) else { return nil }
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: L10n.locale)
        style.timeZone = .gmt // the day has no hour: don't let the time zone move it
        return day.formatted(style)
    }

    func refreshIfDue() async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 86_400 { return }
        do {
            let data = try await download()
            lastCheck = Date()
            guard ClaudePrices.use(data) else {
                Support.log("prices: the downloaded file isn't valid, keeping \(table.updated)")
                return
            }
            if table != ClaudePrices.current { table = ClaudePrices.current }
            Support.log("prices: downloaded, using \(table.updated)")
        } catch {
            Support.log("prices: download failed (\((error as NSError).domain) \((error as NSError).code))")
        }
    }
}
