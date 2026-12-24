import Foundation

/// What one line of a Codex session log gives (Claude lines give a `ClaudeMessage`).
enum LogRecord: Sendable, Equatable, Codable {
    /// Codex token use for one turn.
    case codexTokens(CodexTokens)
    /// Codex's weekly limit as it logged it at that moment.
    case codexWeekly(WeeklyReading)
}

struct ClaudeMessage: Sendable, Equatable, Codable {
    var t: Double
    var id: String?
    var model: String
    var input: Double, output: Double, cacheWrite: Double, cacheRead: Double
    /// Part of `cacheWrite` kept for an hour instead of 5 minutes.
    var cacheWrite1h: Double = 0

    /// Everything sent to the model in this request.
    var prompt: Double { input + cacheWrite + cacheRead }

    /// This copy of a message with whatever an earlier copy of it had counted higher.
    func completing(_ earlier: ClaudeMessage) -> ClaudeMessage {
        var merged = self
        merged.t = earlier.t
        merged.input = max(input, earlier.input)
        merged.output = max(output, earlier.output)
        merged.cacheWrite = max(cacheWrite, earlier.cacheWrite)
        merged.cacheRead = max(cacheRead, earlier.cacheRead)
        merged.cacheWrite1h = max(cacheWrite1h, earlier.cacheWrite1h)
        return merged
    }
}

/// Codex's weekly limit at a moment, and when it said it would reset.
struct WeeklyReading: Sendable, Equatable, Codable {
    var t: Double // seconds since 1970, like `resetsAt`
    var used: Double
    var resetsAt: Double?
}

struct CodexTokens: Sendable, Equatable, Codable {
    var t: Double
    var model: String
    var input: Double, cached: Double, output: Double
}

/// Turns log lines into records. Pure functions, so they're tested against saved sample lines.
enum LogParser {
    /// A Claude Code line: an assistant message with `usage`; anything else is nil.
    static func claude(_ line: Substring) -> ClaudeMessage? {
        guard line.containsBytes("\"usage\""), let json = parse(line),
              let message = json["message"] as? [String: Any], message["role"] as? String == "assistant",
              let model = message["model"] as? String, !model.hasPrefix("<"),
              let usage = message["usage"] as? [String: Any],
              let t = Support.parseISODate(json["timestamp"])?.timeIntervalSince1970 else { return nil }
        let n = { Support.double(usage[$0]) ?? 0 }
        return ClaudeMessage(t: t, id: message["id"] as? String, model: model,
                             input: n("input_tokens"), output: n("output_tokens"),
                             cacheWrite: n("cache_creation_input_tokens"), cacheRead: n("cache_read_input_tokens"),
                             cacheWrite1h: Support.double((usage["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"]) ?? 0)
    }

    /// The parts of a Codex line Glance uses. `model` carries the model of the latest turn context
    /// (it's updated when the line is one).
    static func codex(_ line: Substring, model: inout String?) -> (records: [LogRecord], cwd: String?, isHelper: Bool?) {
        guard line.containsBytes("\"turn_context\"") || line.containsBytes("\"token_count\"") || line.containsBytes("\"session_meta\""),
              let json = parse(line), let payload = json["payload"] as? [String: Any] else { return ([], nil, nil) }
        switch json["type"] as? String {
        case "session_meta":
            // Sessions Codex starts itself (e.g. its guardian) have `source: {"subagent": …}`.
            let helper = (payload["source"] as? [String: Any])?["subagent"] != nil
            return ([], payload["cwd"] as? String, helper)
        case "turn_context":
            model = payload["model"] as? String ?? model
            return ([], payload["cwd"] as? String, nil)
        default:
            guard let t = Support.parseISODate(json["timestamp"])?.timeIntervalSince1970 else { return ([], nil, nil) }
            var records: [LogRecord] = []
            if let info = payload["info"] as? [String: Any], let last = info["last_token_usage"] as? [String: Any] {
                let n = { Support.double(last[$0]) ?? 0 }
                records.append(.codexTokens(CodexTokens(t: t, model: model ?? "codex",
                                                        input: max(n("input_tokens") - n("cached_input_tokens"), 0),
                                                        cached: n("cached_input_tokens"), output: n("output_tokens"))))
            }
            // The weekly window is "secondary" on plans with a 5-hour limit and "primary" on plans
            // that only have the weekly one; pick it by length (7 days = 10 080 min).
            if let limits = payload["rate_limits"] as? [String: Any],
               let weekly = ["primary", "secondary"].lazy.compactMap({ limits[$0] as? [String: Any] })
                   .first(where: { Support.double($0["window_minutes"]) == 10_080 }) ?? limits["secondary"] as? [String: Any],
               let used = Support.double(weekly["used_percent"]) {
                records.append(.codexWeekly(WeeklyReading(t: t, used: used, resetsAt: Support.double(weekly["resets_at"]))))
            }
            return (records, nil, nil)
        }
    }

    /// A top-level string field read without parsing the whole line (lines can be megabytes long
    /// with screenshots in them): `"cwd":"/Users/…"` → "/Users/…".
    static func stringField(_ name: String, in line: Substring) -> String? {
        guard let start = line.endOfBytes("\"\(name)\":\""), let end = line.utf8[start...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return String(line[start..<end])
    }

    static func parse(_ line: Substring) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}

/// Token use of one model in one hour: what the index keeps instead of every message, which is
/// enough for daily charts and Estadísticas and far smaller.
struct HourTokens: Sendable, Equatable, Codable {
    var provider: Provider
    /// Start of the hour, seconds since 1970.
    var hour: Double
    var model: String
    var input: Double = 0, output: Double = 0, cacheWrite: Double = 0, cacheRead: Double = 0
    /// Part of `cacheWrite` kept for an hour instead of 5 minutes.
    var cacheWrite1h: Double = 0
    /// True for the requests priced as long prompts, kept apart from the rest of the hour.
    var longPrompt = false

    var isEmpty: Bool { input == 0 && output == 0 && cacheWrite == 0 && cacheRead == 0 }

    static func start(of t: Double) -> Double { (t / 3600).rounded(.down) * 3600 }
}

/// Session logs of the last 31 days, parsed once and then read incrementally: each file remembers
/// how far it was read, and later updates only parse the lines appended since. It keeps totals per
/// hour and model (and Codex's weekly % only when it changes), and is saved to disk, so a new launch
/// only reads what changed (logs can add up to hundreds of MB).
actor LogIndex {
    static let shared = LogIndex()

    /// Everything Glance knows about one log file.
    struct FileInfo: Sendable, Codable {
        var provider: Provider
        var modified: Date
        var cwd: String?
        /// Latest model seen (Claude: last assistant message; Codex: last turn context).
        var model: String?
        /// Sessions a CLI starts by itself: Codex's guardian, Claude Code's subagents.
        var isHelper = false
    }

    private struct FileState: Codable {
        var info: FileInfo
        var offset: UInt64 = 0
        /// "<hour>|<model>" → totals, with "|long" at the end for long prompts.
        var hours: [String: HourTokens] = [:]
        /// Codex weekly % readings, one per change.
        var weekly: [WeeklyReading] = []
        /// Claude Code writes a message several times while it streams, each with the tokens so far.
        /// Kept to replace what it added when the next, more complete one arrives.
        var lastMessage: ClaudeMessage?

        mutating func add(_ message: ClaudeMessage) {
            var message = message
            if let id = message.id, let previous = lastMessage, previous.id == id {
                add(HourTokens(previous), times: -1)
                message = message.completing(previous)
            }
            add(HourTokens(message))
            lastMessage = message
        }

        mutating func add(_ tokens: HourTokens, times: Double = 1) {
            let key = "\(Int(tokens.hour))|\(tokens.model)" + (tokens.longPrompt ? "|long" : "")
            var total = hours[key] ?? HourTokens(provider: tokens.provider, hour: tokens.hour, model: tokens.model, longPrompt: tokens.longPrompt)
            total.input += tokens.input * times
            total.output += tokens.output * times
            total.cacheWrite += tokens.cacheWrite * times
            total.cacheRead += tokens.cacheRead * times
            total.cacheWrite1h += tokens.cacheWrite1h * times
            hours[key] = total.isEmpty ? nil : total
        }
    }

    private var files: [String: FileState]
    /// Limits the stored hours were split with, per model.
    private var longPromptLimits: [String: Double] = [:]
    static let horizon: TimeInterval = 31 * 86_400
    /// Bump when what's stored per file changes, so an old index is rebuilt instead of misread.
    private static let formatVersion = 6
    private let storeURL: URL
    private let chunkSize: Int

    private struct Stored: Codable {
        var version: Int
        var files: [String: FileState]
        var longPromptLimits: [String: Double]
    }

    init(storeURL: URL = Support.privateFile("log-index.json"), chunkSize: Int = 4_000_000) {
        self.storeURL = storeURL
        self.chunkSize = chunkSize
        let stored = (try? Data(contentsOf: storeURL)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        if let stored, stored.version == Self.formatVersion {
            files = stored.files
            longPromptLimits = stored.longPromptLimits
        } else {
            files = [:]
        }
    }

    /// Long prompts are told apart while reading, so when the price list changes a model's limit,
    /// the logs with that model are read again.
    private func applyLongPromptLimits() -> Bool {
        let limits = ClaudePrices.current.longPromptLimits
        guard limits != longPromptLimits else { return false }
        let changed = Set(limits.keys).union(longPromptLimits.keys).filter { limits[$0] != longPromptLimits[$0] }
        files = files.filter { _, state in
            !state.hours.values.contains { hour in changed.contains { PriceTable.matches(hour.model, entry: $0) } }
        }
        longPromptLimits = limits
        return true
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Stored(version: Self.formatVersion, files: files, longPromptLimits: longPromptLimits)) else { return }
        try? Support.writePrivate(data, to: storeURL)
    }

    /// Brings the index up to date for these accounts' folders.
    func update(_ folders: [(Provider, URL)]) {
        let cutoff = Date().addingTimeInterval(-Self.horizon)
        var changed = applyLongPromptLimits()
        for (provider, dir) in folders {
            let root = dir.appendingPathComponent(provider == .claude ? "projects" : "sessions")
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            for case let found as URL in e where found.pathExtension == "jsonl" {
                let url = found.resolvingSymlinksInPath()
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let modified = values?.contentModificationDate, modified > cutoff else { continue }
                if files[url.path]?.info.modified == modified { continue }
                read(url, provider: provider, modified: modified, size: UInt64(values?.fileSize ?? 0))
                changed = true
            }
        }
        let before = files.count
        files = files.filter { $0.value.info.modified > cutoff }
        if changed || files.count != before { save() }
    }

    /// Hourly token totals from files under `folders`, for hours starting at or after `since`'s hour.
    func hourTokens(in folders: [URL], since: Date) -> [HourTokens] {
        let start = HourTokens.start(of: since.timeIntervalSince1970)
        return matching(folders).flatMap(\.hours.values).filter { $0.hour >= start }
    }

    /// Codex weekly % readings from files under `folders`, since `since`, oldest first.
    func weeklyReadings(in folders: [URL], since: Date) -> [WeeklyReading] {
        let start = since.timeIntervalSince1970
        return matching(folders).flatMap(\.weekly).filter { $0.t >= start }.sorted { $0.t < $1.t }
    }

    /// Files under `folders` changed since `since`, with their path.
    func files(in folders: [URL], since: Date) -> [(path: String, info: FileInfo)] {
        let prefixes = Self.prefixes(folders)
        return files.filter { path, state in
            state.info.modified >= since && prefixes.contains { path.hasPrefix($0) }
        }
        .map { ($0.key, $0.value.info) }
    }

    /// The model used last in the sessions under `folder`, leaving out the ones the CLI starts itself.
    func latestModel(in folder: URL) -> String? {
        matching([folder]).map(\.info).filter { !$0.isHelper && $0.model != nil }.max { $0.modified < $1.modified }?.model
    }

    private func matching(_ folders: [URL]) -> [FileState] {
        let prefixes = Self.prefixes(folders)
        return files.filter { path, _ in prefixes.contains { path.hasPrefix($0) } }.map(\.value)
    }

    /// Files are stored by resolved path, so a folder reached through a link (`/var` → `/private/var`)
    /// still matches.
    private static func prefixes(_ folders: [URL]) -> [String] {
        folders.map { $0.resolvingSymlinksInPath().path + "/" }
    }

    /// Claude Code keeps a session's subagents in a folder next to its log:
    /// `<session>/subagents/agent-1.jsonl` belongs to `<session>.jsonl`. Nil for any other log.
    static func parentSession(of path: String) -> String? {
        path.range(of: "/subagents/").map { path[..<$0.lowerBound] + ".jsonl" }
    }

    private func read(_ url: URL, provider: Provider, modified: Date, size: UInt64) {
        let new = FileState(info: FileInfo(provider: provider, modified: modified,
                                           isHelper: provider == .claude && Self.parentSession(of: url.path) != nil))
        var state = files[url.path] ?? new
        if size < state.offset { state = new } // rewritten
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: state.offset)
        // In pieces: a session's log can be hundreds of MB. Only complete lines are parsed; one
        // still being written is read next time.
        var model = state.info.model
        var pending = Data()
        var isOpen = true
        while isOpen {
            autoreleasepool {
                guard let piece = try? handle.read(upToCount: chunkSize), !piece.isEmpty else {
                    isOpen = false
                    return
                }
                guard let lastNewline = piece.lastIndex(of: UInt8(ascii: "\n")) else {
                    pending.append(piece)
                    return
                }
                pending.append(piece[piece.startIndex...lastNewline])
                state.offset += UInt64(pending.count)
                parse(pending, provider: provider, into: &state, model: &model)
                pending = Data(piece[piece.index(after: lastNewline)...])
            }
        }
        state.info.modified = modified
        files[url.path] = state
    }

    private func parse(_ lines: Data, provider: Provider, into state: inout FileState, model: inout String?) {
        for bytes in String(decoding: lines, as: UTF8.self).utf8.split(separator: UInt8(ascii: "\n")) {
            let line = Substring(bytes)
            switch provider {
            case .claude:
                // Latest project folder of the session (it can change mid-session).
                if let cwd = LogParser.stringField("cwd", in: line) { state.info.cwd = cwd }
                if let message = LogParser.claude(line) {
                    state.info.model = message.model
                    state.add(message)
                }
            case .codex:
                let parsed = LogParser.codex(line, model: &model)
                if let cwd = parsed.cwd { state.info.cwd = cwd }
                if let helper = parsed.isHelper { state.info.isHelper = helper }
                state.info.model = model
                for record in parsed.records {
                    switch record {
                    case let .codexTokens(c):
                        state.add(HourTokens(provider: .codex, hour: HourTokens.start(of: c.t), model: c.model,
                                             input: c.input, output: c.output, cacheRead: c.cached))
                    case let .codexWeekly(reading):
                        if state.weekly.last.map({ $0.used != reading.used || WeeklyUse.isNewCycle(from: $0, to: reading) }) ?? true {
                            state.weekly.append(reading)
                        }
                    }
                }
            }
        }
    }
}

/// Searches that compare bytes: `String`'s own compare characters, which takes many times longer on
/// lines of megabytes.
private extension Substring {
    func containsBytes(_ text: String) -> Bool { endOfBytes(text) != nil }

    /// Where the first appearance of `text` ends.
    func endOfBytes(_ text: String) -> Index? {
        let text = Array(text.utf8)
        let offset: Int?? = utf8.withContiguousStorageIfAvailable { (line: UnsafeBufferPointer<UInt8>) -> Int? in
            guard let base = line.baseAddress, let found = memmem(base, line.count, text, text.count) else { return nil }
            return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(found)) + text.count
        }
        return (offset ?? nil).map { utf8.index(startIndex, offsetBy: $0) }
    }
}

private extension HourTokens {
    init(_ message: ClaudeMessage) {
        self.init(provider: .claude, hour: HourTokens.start(of: message.t), model: message.model,
                  input: message.input, output: message.output,
                  cacheWrite: message.cacheWrite, cacheRead: message.cacheRead, cacheWrite1h: message.cacheWrite1h,
                  longPrompt: ClaudePrices.isLongPrompt(model: message.model, prompt: message.prompt))
    }
}
