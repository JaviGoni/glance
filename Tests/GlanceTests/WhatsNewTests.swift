import Foundation
import Testing
@testable import Glance

@MainActor
struct WhatsNewTests {
    @Test func opensOncePerVersionWithNews() throws {
        let name = "glance-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // Coming from 0.4 (or from before this was stored), 0.5 opens the pane the first time only.
        #expect(!Changelog.shouldShowOnLaunch(defaults: defaults, version: "0.4"))
        #expect(Changelog.shouldShowOnLaunch(defaults: defaults, version: "0.5"))
        #expect(!Changelog.shouldShowOnLaunch(defaults: defaults, version: "0.5"))
        // A version nobody wrote news for stays quiet.
        #expect(!Changelog.shouldShowOnLaunch(defaults: defaults, version: "99.0"))
    }

    /// The version about to be published (in build.sh) needs its news, first in the list. A version with
    /// three numbers, such as 0.5.1, only has fixes and stays quiet.
    @Test func versionInBuildScriptHasNews() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("build.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        let match = try #require(text.firstMatch(of: /CFBundleShortVersionString<\/key><string>([\d.]+)<\/string>/))
        let version = String(match.1)
        guard version.split(separator: ".").count == 2 else { return }
        #expect(Changelog.versions.first?.version == version)
        #expect(Changelog.news(for: version)?.items.isEmpty == false)
    }

    @Test func opensWhenNothingWasStoredBefore() throws {
        let name = "glance-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Changelog.shouldShowOnLaunch(defaults: defaults, version: "0.5"))
    }
}
