import Foundation
import Testing
@testable import Glance

/// Session logs of Claude Code and Codex, and the incremental index built on them.
struct LogTests {
    @Test func claudeLines() throws {
        let messages = try Fixture.lines("claude-session.jsonl").compactMap(LogParser.claude)
        // User line ignored, synthetic model ignored; the duplicate stays (consumers dedupe by id).
        #expect(messages.map(\.id) == ["msg_1", "msg_1", "msg_3"])
        #expect(messages[0].model == "claude-opus-5-5")
        #expect(messages[0].cacheRead == 10_000)
        #expect(messages[2].model == "claude-sonnet-5-5")
    }

    @Test func codexLines() throws {
        var model: String?
        var records: [LogRecord] = []
        var helper: Bool?
        var cwd: String?
        for line in try Fixture.lines("codex-session.jsonl") {
            let parsed = LogParser.codex(line, model: &model)
            records += parsed.records
            helper = parsed.isHelper ?? helper
            cwd = parsed.cwd ?? cwd
        }
        #expect(helper == false)
        #expect(cwd == "/Users/persona/Proyectos/App")
        #expect(model == "gpt-6-luna")
        let weekly = records.compactMap { record -> Double? in
            if case let .codexWeekly(reading) = record { return reading.used }
            return nil
        }
        #expect(weekly == [10, 12.5]) // the 10 080-minute window, not the 5-hour one
        let tokens = records.compactMap { record -> CodexTokens? in
            if case let .codexTokens(t) = record { return t }
            return nil
        }
        #expect(tokens.first?.input == 200) // 1000 input minus 800 cached
        #expect(tokens.first?.cached == 800)
        #expect(tokens.first?.model == "gpt-6-luna")
    }

    @Test func codexHelperSession() throws {
        var model: String?
        let parsed = LogParser.codex(try Fixture.lines("codex-helper-session.jsonl")[0], model: &model)
        #expect(parsed.isHelper == true)
    }

    @Test func stringFieldWithoutParsing() {
        let line: Substring = #"{"type":"user","cwd":"/Users/persona/Proyectos/Glance","message":{}}"#
        #expect(LogParser.stringField("cwd", in: line) == "/Users/persona/Proyectos/Glance")
        #expect(LogParser.stringField("missing", in: line) == nil)
    }

    @Test func claudeBackfillSpreadsWeeklyUsage() {
        let hours = [HourTokens(provider: .claude, hour: 7200, model: "claude-opus-5-5", input: 100, output: 50),
                     HourTokens(provider: .claude, hour: 10_800, model: "claude-opus-5-5", input: 300, output: 150)]
        let events = Backfill.claudeEvents(hours, weekUsed: 10, windowStart: Date(timeIntervalSince1970: 7200))
        #expect(events.count == 2)
        #expect(abs(events.reduce(0) { $0 + $1.percent } - 10) < 0.0001)
        #expect(abs(events[1].percent - 7.5) < 0.0001) // three times the weight of the first hour
    }

    @Test func codexBackfillHandlesWeeklyReset() {
        let events = WeeklyUse.increases([(1, 10), (2, 15), (3, 2), (4, 2)].map { WeeklyReading(t: $0.0, used: $0.1) })
        #expect(events == [UsageEvent(t: 2, percent: 5), UsageEvent(t: 3, percent: 2)]) // after a reset the new value counts
    }

    /// The index only parses what was appended, never repeats records, and leaves a half-written
    /// line for the next update.
    @Test func incrementalIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("glance-tests-\(UUID().uuidString)")
        let file = root.appendingPathComponent("projects/demo/session.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = try Fixture.lines("claude-session.jsonl").map(String.init)
        let index = LogIndex(storeURL: root.appendingPathComponent("index.json"))
        let since = Date(timeIntervalSince1970: 0)

        try (lines[0...1].joined(separator: "\n") + "\n").write(to: file, atomically: false, encoding: .utf8)
        await index.update([(.claude, root)])
        #expect(await index.hourTokens(in: [root], since: since).map(\.input) == [100])

        // Appended: the same message again (written twice while streaming) and the start of another.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        handle.write(Data((lines[2] + "\n" + lines[4].prefix(40)).utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: file.path)
        await index.update([(.claude, root)])
        #expect(await index.hourTokens(in: [root], since: since).map(\.input) == [100]) // the repeat isn't added

        // The rest of the half-written line arrives.
        let rest = try FileHandle(forWritingTo: file)
        try rest.seekToEnd()
        rest.write(Data((lines[4].dropFirst(40) + "\n").utf8))
        try rest.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: file.path)
        await index.update([(.claude, root)])
        let hours = await index.hourTokens(in: [root], since: since).sorted { $0.hour < $1.hour }
        #expect(hours.map(\.model) == ["claude-opus-5-5", "claude-sonnet-5-5"]) // one total per hour and model
        #expect(hours.map(\.input) == [100, 200])
        let session = try #require(await index.files(in: [root], since: since).first)
        #expect(session.info.cwd == "/Users/persona/Proyectos/Otro") // latest folder of the session
        #expect(session.info.model == "claude-sonnet-5-5")

        // A new index reads the saved state and doesn't parse the file again.
        let reopened = LogIndex(storeURL: root.appendingPathComponent("index.json"))
        #expect(await reopened.hourTokens(in: [root], since: since).count == 2)
    }

    private func message(_ id: String, output: Int) -> String {
        #"{"timestamp":"2026-12-23T10:00:00.000Z","message":{"role":"assistant","id":"\#(id)","model":"claude-opus-5-6","usage":{"input_tokens":10,"output_tokens":\#(output),"cache_read_input_tokens":100}}}"# + "\n"
    }

    /// Claude Code writes a message several times while it streams; the last copy has all its output.
    /// Read in pieces smaller than a line, and with the last copy arriving in a later update.
    @Test(arguments: [7, 4_000_000]) func streamedMessageCountsItsFinalTokens(chunkSize: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("glance-tests-\(UUID().uuidString)")
        let file = root.appendingPathComponent("projects/demo/s.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let all = Date(timeIntervalSince1970: 0)
        let store = root.appendingPathComponent("index.json")
        let first = message("a", output: 1) + message("a", output: 40) + message("b", output: 2)
        try first.write(to: file, atomically: true, encoding: .utf8)
        let index = LogIndex(storeURL: store, chunkSize: chunkSize)
        await index.update([(.claude, root)])
        #expect(await index.hourTokens(in: [root], since: all).map(\.output) == [42])

        try (first + message("b", output: 60)).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
        let reopened = LogIndex(storeURL: store, chunkSize: chunkSize) // it remembers the last message
        await reopened.update([(.claude, root)])
        let hour = try #require(await reopened.hourTokens(in: [root], since: all).first)
        #expect(hour.output == 100)
        #expect(hour.input == 20)
        #expect(hour.cacheRead == 200)
    }

    @Test func weeklyCorrectionsAreNotResets() {
        let day = 86_400.0, reset = 7 * 86_400.0
        func used(_ readings: [(Double, Double, Double?)]) -> [Double] {
            WeeklyUse.increases(readings.map { WeeklyReading(t: $0.0, used: $0.1, resetsAt: $0.2) }).map(\.percent)
        }
        #expect(used([(1, 40, reset), (2, 39, reset + 5), (3, 41, reset)]) == [1])
        #expect(used([(1, 40, reset), (2, 5, reset), (3, 40, reset)]) == []) // an old number in between
        #expect(used([(1, 40, nil), (2, 39, nil), (3, 41, nil)]) == [1])
        #expect(used([(1, 10, reset), (2, 12, 2 * reset)]) == [12]) // a new week, already past the old %
        #expect(used([(1, 40, reset), (2, 0, nil), (3, 3, 2 * reset)]) == [3])
        #expect(used([(1, 40, reset), (2, 1, reset + 2 * day)]) == [1]) // Codex reset it early
    }

    /// Claude Code's subagents write their own logs: not sessions, but activity of the one that
    /// started them. Nor is their model the one the user chose.
    @Test func subagentsBelongToTheirSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("glance-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, model: String, minutesAgo: Double) throws {
            let file = root.appendingPathComponent("projects/demo/" + path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let line = message("a", output: 1).replacingOccurrences(of: "claude-opus-5-6", with: model)
            try line.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-minutesAgo * 60)], ofItemAtPath: file.path)
        }
        try write("one.jsonl", model: "claude-opus-5-6", minutesAgo: 60)
        try write("one/subagents/agent-1.jsonl", model: "claude-haiku-5-5", minutesAgo: 1)
        try write("one/subagents/agent-2.jsonl", model: "claude-haiku-5-5", minutesAgo: 2)
        try write("two.jsonl", model: "claude-sonnet-5-6", minutesAgo: 90)
        let index = LogIndex(storeURL: root.appendingPathComponent("index.json"))
        let active = await Stats.sessions(claudeDirs: [root], codexDirs: [], since: Date().addingTimeInterval(-15 * 60), index: index)
        #expect(active.map(\.model) == ["Opus 5.6"])
        #expect(await index.latestModel(in: root) == "claude-opus-5-6")
        #expect(await index.hourTokens(in: [root], since: Date(timeIntervalSince1970: 0)).count == 4) // their tokens still count
    }

    @Test(arguments: [
        ("claude-opus-5-6", "Opus 5.6"), ("claude-opus-5", "Opus 5"), ("claude-haiku-4-5-20251001", "Haiku 4.5"),
        ("claude-opus-4-20250514", "Opus 4"), ("claude-3-5-sonnet-20241022", "Sonnet 3.5"), ("claude-fable-5-latest", "Fable 5 latest"),
        ("gpt-6-luna", "GPT-6 Luna"), ("gpt-5.1-codex-max", "GPT-5.1 Codex Max"), ("codex", "codex"),
        ("claude-opus-5-6[1m]", "claude-opus-5-6[1m]"), ("o3-mini", "o3-mini"), ("claude", "claude"), ("", ""),
    ])
    func modelNames(id: String, name: String) {
        #expect(ModelName.short(id) == name)
    }
}
