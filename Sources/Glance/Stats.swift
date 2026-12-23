import Foundation

/// Token use of one model over a period, read from the CLIs' local logs.
struct ModelTokens: Sendable {
    var model: String
    var input: Double = 0
    var output: Double = 0
    /// All cache writes; `cacheWrite1h` is the part kept for an hour, which costs more.
    var cacheWrite: Double = 0
    var cacheWrite1h: Double = 0
    var cacheRead: Double = 0
    /// What requests with a long prompt cost on top of the usual price (Haiku 5.5).
    private(set) var longPromptSurcharge: Double = 0

    var total: Double { input + output + cacheWrite + cacheRead }

    /// What these tokens would cost at API prices, or nil for models without a known price.
    var estimatedCost: Double? {
        guard let p = ClaudePrices.forModel(model) else { return nil }
        let writes = (cacheWrite - cacheWrite1h) * 1.25 + cacheWrite1h * 2
        return (input * p.input + writes * p.input + cacheRead * p.cacheRead + output * p.output) / 1_000_000 + longPromptSurcharge
    }

    mutating func add(_ hour: HourTokens) {
        input += hour.input
        output += hour.output
        cacheWrite += hour.cacheWrite
        cacheWrite1h += hour.cacheWrite1h
        cacheRead += hour.cacheRead
        if hour.longPrompt == true {
            let usual = ModelTokens(model: model, input: hour.input, output: hour.output, cacheWrite: hour.cacheWrite,
                                    cacheWrite1h: hour.cacheWrite1h, cacheRead: hour.cacheRead).estimatedCost ?? 0
            longPromptSurcharge += usual * (ClaudePrices.longPromptMultiplier - 1)
        }
    }
}

/// A session with recent activity in a CLI's logs.
struct ActiveSession: Sendable, Identifiable {
    var id: String { path }
    var path: String
    var provider: Provider
    var project: String
    var model: String?
    var lastActivity: Date
}

/// Anthropic API list prices per million tokens, checked 2026-12-23 against
/// platform.claude.com/docs/en/about-claude/pricing. Cache writes cost 1.25× input (5 minutes) or
/// 2× (1 hour). Haiku 5.5 costs more for long prompts (`isLongPrompt`). OpenAI models have no entry: Codex shows tokens only.
enum ClaudePrices {
    struct Price { let input, output, cacheRead: Double }

    /// Most specific prefix first.
    private static let table: [(prefix: String, price: Price)] = [
        ("claude-fable-5-2", Price(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-fable-5-1", Price(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-fable-5", Price(input: 10, output: 50, cacheRead: 1)),
        ("claude-mythos-5-2", Price(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-mythos-5-1", Price(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-mythos-5", Price(input: 10, output: 50, cacheRead: 1)),
        ("claude-opus-5-6", Price(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-5-5", Price(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-5", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-8", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-7", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-6", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-5", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4", Price(input: 15, output: 75, cacheRead: 1.5)),
        ("claude-sonnet-5-6", Price(input: 2, output: 10, cacheRead: 0.10)),
        ("claude-sonnet-5-5", Price(input: 2, output: 10, cacheRead: 0.10)),
        ("claude-sonnet-5", Price(input: 2, output: 10, cacheRead: 0.20)),
        ("claude-sonnet-4", Price(input: 3, output: 15, cacheRead: 0.3)),
        ("claude-haiku-5-5", Price(input: 0.10, output: 0.50, cacheRead: 0.01)),
        ("claude-haiku-4-5", Price(input: 1, output: 5, cacheRead: 0.1)),
    ]

    /// Every price of a Haiku 5.5 request, output and cache included, is five times higher when its
    /// prompt is over 100 000 tokens. The table has the lower ones.
    static let longPromptMultiplier = 5.0
    static let longPromptModel = "claude-haiku-5-5"

    /// `prompt`: all the input tokens of one request, cache reads and writes included.
    static func isLongPrompt(model: String, prompt: Double) -> Bool {
        model.hasPrefix(longPromptModel) && prompt > 100_000
    }

    static func forModel(_ model: String) -> Price? {
        // The version must end there: "claude-fable-5-20260401" is Fable 5, not 5.2.
        table.first { model.hasPrefix($0.prefix) && model.dropFirst($0.prefix.count).first?.isNumber != true }?.price
    }
}

/// Tokens per model and active sessions, from the log index (`LogIndex`), which only parses what
/// was appended to the logs since the last time.
enum Stats {
    /// Tokens per model since `since`, across the given config folders.
    static func tokens(claudeDirs: [URL], codexDirs: [URL], since: Date) async -> [ModelTokens] {
        let index = LogIndex.shared
        await index.update(claudeDirs.map { (.claude, $0) } + codexDirs.map { (.codex, $0) })
        var byModel: [String: ModelTokens] = [:]
        for hour in await index.hourTokens(in: claudeDirs + codexDirs, since: since) {
            var entry = byModel[hour.model] ?? ModelTokens(model: hour.model)
            entry.add(hour)
            byModel[hour.model] = entry
        }
        return byModel.values.sorted { $0.total > $1.total }
    }

    /// Sessions whose log changed since `since`, newest first. Codex helper sessions (subagents
    /// such as its guardian) are left out.
    static func sessions(claudeDirs: [URL], codexDirs: [URL], since: Date) async -> [ActiveSession] {
        let index = LogIndex.shared
        await index.update(claudeDirs.map { (.claude, $0) } + codexDirs.map { (.codex, $0) })
        return await index.files(in: claudeDirs + codexDirs, since: since)
            .filter { !$0.info.isHelper }
            .map { file in
                let url = URL(fileURLWithPath: file.path)
                let project = file.info.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
                    ?? url.deletingLastPathComponent().lastPathComponent
                return ActiveSession(path: file.path, provider: file.info.provider, project: project,
                                     model: file.info.model, lastActivity: file.info.modified)
            }
            .sorted { $0.lastActivity > $1.lastActivity }
    }

    /// Sessions with activity in the last 15 minutes.
    static func activeSessions(claudeDirs: [URL], codexDirs: [URL]) async -> [ActiveSession] {
        await sessions(claudeDirs: claudeDirs, codexDirs: codexDirs, since: Date().addingTimeInterval(-15 * 60))
    }

    /// The most recent session of each provider in the last month, for "última hace 1 día".
    static func lastSessions(claudeDirs: [URL], codexDirs: [URL]) async -> [Provider: ActiveSession] {
        var latest: [Provider: ActiveSession] = [:]
        for session in await sessions(claudeDirs: claudeDirs, codexDirs: codexDirs, since: Date().addingTimeInterval(-LogIndex.horizon))
        where latest[session.provider] == nil {
            latest[session.provider] = session
        }
        return latest
    }
}
