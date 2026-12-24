import Foundation
import Testing
@testable import Glance

/// UserDefaults of its own, erased at the end: tests never touch the user's settings.
final class TestDefaults {
    private let name = "glance-tests-\(UUID().uuidString)"
    let store: UserDefaults
    init() { store = UserDefaults(suiteName: name)! }
    deinit { store.removePersistentDomain(forName: name) }
}

@MainActor
struct SettingsTests {
    private let defaults = TestDefaults()

    @Test func startingValues() {
        let settings = AppSettings(defaults: defaults.store)
        #expect(settings.thresholds == Thresholds(orange: 20, red: 10))
        #expect(settings.providerOrder == [.claude, .codex])
        #expect(settings.menuBarMode == .both)
        #expect(settings.dailySummaryHour == 9)
        #expect(settings.statsModules == Set(StatsModule.allCases))
        #expect(settings.lowAlerts && settings.redAlerts && settings.resetAlerts && settings.paceAlerts && settings.connectionAlerts)
        #expect(settings.hiddenProviders.isEmpty)
    }

    @Test func changesAreThereNextTime() {
        let settings = AppSettings(defaults: defaults.store)
        settings.thresholds.orange = 35 // it used to come back as 10
        settings.thresholds.red = 15
        settings.providerOrder = [.codex, .claude]
        settings.hiddenProviders = [.codex]
        settings.dailySummaryHour = nil
        settings.statsModules = [.cost]
        settings.menuBarMode = .week
        let next = AppSettings(defaults: defaults.store)
        #expect(next.thresholds == Thresholds(orange: 35, red: 15))
        #expect(next.providerOrder == [.codex, .claude])
        #expect(next.hiddenProviders == [.codex])
        #expect(next.dailySummaryHour == nil)
        #expect(next.statsModules == [.cost])
        #expect(next.menuBarMode == .week)
    }

    @Test func strangeValuesFallBack() {
        defaults.store.set(3, forKey: DefaultsKey.alertRemaining)
        defaults.store.set(80, forKey: DefaultsKey.redRemaining)
        defaults.store.set("sideways", forKey: DefaultsKey.menuBarMode)
        defaults.store.set(["codex", "other"], forKey: DefaultsKey.providerOrder)
        let settings = AppSettings(defaults: defaults.store)
        #expect(settings.thresholds == Thresholds(orange: 10, red: 5))
        #expect(settings.menuBarMode == .both)
        #expect(settings.providerOrder == [.codex, .claude])
    }
}
