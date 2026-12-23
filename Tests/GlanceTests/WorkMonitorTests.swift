import Foundation
import Testing
@testable import Glance

/// The menu bar logo spins on FSEvents from the session logs, without polling.
struct WorkMonitorTests {
    @Test @MainActor func writingALogMarksTheProviderAsWorking() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("glance-work-\(UUID().uuidString)")
        let sessions = root.appendingPathComponent("sessions/2026/10/23")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let monitor = WorkMonitor { [(.codex, root)] }
        var changes: [Set<Provider>] = []
        monitor.onChange = { changes.append($0) }
        monitor.start()
        defer { monitor.stop() }
        #expect(monitor.working.isEmpty)

        try Data("{}\n".utf8).write(to: sessions.appendingPathComponent("rollout.jsonl"))
        for _ in 0..<40 where monitor.working.isEmpty { // FSEvents latency is 0.5 s
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(monitor.working == [.codex])
        #expect(changes.first == [.codex])
    }
}
