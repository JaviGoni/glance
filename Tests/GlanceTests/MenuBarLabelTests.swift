import Foundation
import Testing
@testable import Glance

/// The menu bar item is only redrawn when something visible changes. Redrawing it every time made
/// AppKit report an appearance change, which redrew it again: a loop that used a whole CPU core.
@MainActor
struct MenuBarLabelTests {
    private func label(left: Int = 73, dark: Bool = true, angle: Double = 0) -> MenuBarLabel {
        MenuBarLabel(parts: [.init(provider: .claude, values: [.init(left: left, level: .normal)])], colored: true, dark: dark,
                     spinning: angle == 0 ? [] : [.claude], angle: angle)
    }

    @Test func sameLabelIsNotSetAgain() {
        let renderer = MenuBarLabelRenderer()
        #expect(renderer.needsUpdate(to: label()))
        #expect(!renderer.needsUpdate(to: label()))
        #expect(renderer.needsUpdate(to: label(left: 72)))
        #expect(renderer.needsUpdate(to: label(left: 72, dark: false)))
        #expect(!renderer.needsUpdate(to: label(left: 72, dark: false)))
    }

    @Test func spinningReusesItsFrames() {
        let renderer = MenuBarLabelRenderer()
        for step in 1...60 { #expect(renderer.image(for: label(angle: Double(step % 12) * 30)) != nil) }
        #expect(renderer.renderCount == 12)
    }

    @Test func noProvidersNoImage() {
        let renderer = MenuBarLabelRenderer()
        #expect(renderer.image(for: MenuBarLabel(parts: [], colored: false, dark: false)) == nil)
    }

    @Test func newVersionAddsAnIcon() throws {
        let renderer = MenuBarLabelRenderer()
        var updated = label()
        updated.hasUpdate = true
        #expect(renderer.needsUpdate(to: label()))
        #expect(renderer.needsUpdate(to: updated))
        let plain = try #require(renderer.image(for: label()))
        let withIcon = try #require(renderer.image(for: updated))
        #expect(withIcon.size.width > plain.size.width)
        #expect(withIcon.size.height == plain.size.height)
        #expect(withIcon.isTemplate)
    }

    private func windows(_ fiveHour: Double?, _ week: Double?) -> [UsageWindow] {
        [fiveHour.map { UsageWindow(id: UsageWindow.fiveHourID, label: "a", usedPercent: 100 - $0) },
         week.map { UsageWindow(id: UsageWindow.weekID, label: "b", usedPercent: 100 - $0) }].compactMap { $0 }
    }

    @Test func showsTheLowestAccountWithItsOwnThresholds() {
        let reading = MenuBarReading(provider: .claude, accounts: [
            (windows(30, 90), Thresholds(orange: 20, red: 10)), (windows(35, 40), Thresholds(orange: 50, red: 25)),
        ])
        #expect(reading.part(.both).values == [.init(left: 30, level: .normal), .init(left: 40, level: .warning)])
        #expect(reading.part(.fiveHour).values.map(\.left) == [30])
        #expect(reading.part(.week).values.map(\.left) == [40])
    }

    @Test func plansWithoutAFiveHourLimit() {
        let reading = MenuBarReading(provider: .codex, accounts: [(windows(nil, 36), Thresholds(orange: 20, red: 10))])
        #expect(reading.part(.both).values.map(\.left) == [36])
        #expect(!reading.description.contains("5"))
    }

    @Test func descriptionHasALinePerProviderAndTheNewVersion() {
        let claude = MenuBarReading(provider: .claude, accounts: [(windows(73, 60), Thresholds(orange: 20, red: 10))])
        let codex = MenuBarReading(provider: .codex, accounts: [([], Thresholds(orange: 20, red: 10))])
        let lines = MenuBarReading.description([claude, codex], newVersion: "Glance 0.6").split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[0].contains("73") && lines[0].contains("60"))
        #expect(lines[2].hasPrefix("Glance 0.6"))
        #expect(MenuBarReading.description([], newVersion: nil) == "Glance")
    }
}
