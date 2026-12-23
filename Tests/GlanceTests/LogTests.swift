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
            if case let .codexWeekly(_, used) = record { return used }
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
        let events = Backfill.codexEvents([(t: 1, used: 10), (t: 2, used: 15), (t: 3, used: 2), (t: 4, used: 2)])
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
}
