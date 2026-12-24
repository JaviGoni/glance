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
        if hour.longPrompt, let rule = ClaudePrices.longPrompt(for: model) {
            let usual = ModelTokens(model: model, input: hour.input, output: hour.output, cacheWrite: hour.cacheWrite,
                                    cacheWrite1h: hour.cacheWrite1h, cacheRead: hour.cacheRead).estimatedCost ?? 0
            longPromptSurcharge += usual * (rule.multiplier - 1)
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

    /// Sessions with activity since `since`, newest first. The ones a CLI starts by itself aren't
    /// listed; what Claude Code's subagents do counts as activity of the session that started them.
    static func sessions(claudeDirs: [URL], codexDirs: [URL], since: Date, index: LogIndex = .shared) async -> [ActiveSession] {
        await index.update(claudeDirs.map { (.claude, $0) } + codexDirs.map { (.codex, $0) })
        let files = await index.files(in: claudeDirs + codexDirs, since: Date().addingTimeInterval(-LogIndex.horizon))
        var subagents: [String: Date] = [:]
        for file in files where file.info.isHelper {
            guard let parent = LogIndex.parentSession(of: file.path) else { continue }
            subagents[parent] = max(subagents[parent] ?? .distantPast, file.info.modified)
        }
        return files.filter { !$0.info.isHelper }
            .map { file in
                let url = URL(fileURLWithPath: file.path)
                let project = file.info.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
                    ?? url.deletingLastPathComponent().lastPathComponent
                return ActiveSession(path: file.path, provider: file.info.provider, project: project,
                                     model: file.info.model.map(ModelName.short),
                                     lastActivity: max(file.info.modified, subagents[file.path] ?? .distantPast))
            }
            .filter { $0.lastActivity >= since }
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
