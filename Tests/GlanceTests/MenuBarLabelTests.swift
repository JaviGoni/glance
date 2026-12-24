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
}
