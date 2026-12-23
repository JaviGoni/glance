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

    @Test func opensWhenNothingWasStoredBefore() throws {
        let name = "glance-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Changelog.shouldShowOnLaunch(defaults: defaults, version: "0.5"))
    }
}
