import AppKit
import SwiftUI

/// Everything that decides how the menu bar item looks: two equal values give the same image.
struct MenuBarLabel: Hashable {
    struct Value: Hashable {
        let left: Int
        let level: UsageLevel
    }

    struct Part: Hashable {
        let provider: Provider
        let values: [Value]
    }

    var parts: [Part]
    var colored: Bool
    var dark: Bool
    var spinning: Set<Provider> = []
    var angle: Double = 0
    var scale: CGFloat = 2
    /// A newer Glance can be installed: adds an icon after the numbers.
    var hasUpdate = false
}

/// Draws the label only when it changes, and keeps the frames of the spinning logo so a turn is
/// rendered once and then reused.
@MainActor
final class MenuBarLabelRenderer {
    private var shown: MenuBarLabel?
    private var frames: [MenuBarLabel: NSImage] = [:]
    /// Images actually drawn, for tests.
    private(set) var renderCount = 0

    /// False when `label` is what the menu bar already shows.
    func needsUpdate(to label: MenuBarLabel) -> Bool {
        guard label != shown else { return false }
        shown = label
        return true
    }

    /// Nil when there's no provider to show.
    func image(for label: MenuBarLabel) -> NSImage? {
        guard !label.parts.isEmpty else { return nil }
        if let frame = frames[label] { return frame }
        // One turn is 12 frames; anything beyond a few turns' worth belongs to old numbers.
        if frames.count >= 48 { frames.removeAll() }
        renderCount += 1
        let image = Self.render(label)
        frames[label] = image
        return image
    }

    /// Logos + numbers as one image. Plain: a template the menu bar tints for light/dark.
    /// Colored (some number orange/red): explicit colors, base color picked from the menu bar's appearance.
    private static func render(_ label: MenuBarLabel) -> NSImage? {
        let needsColor = label.colored && label.parts.contains { $0.values.contains { $0.level != .normal } }
        let base: Color = needsColor ? (label.dark ? .white : .black) : .black
        func color(_ level: UsageLevel) -> Color {
            guard needsColor else { return base }
            switch level {
            case .normal: return base
            case .warning: return .orange
            case .critical: return .red
            }
        }
        let content = HStack(spacing: 8) {
            ForEach(label.parts, id: \.provider) { part in
                HStack(spacing: 4) {
                    ProviderLogo(provider: part.provider, size: 15).foregroundStyle(base)
                        .rotationEffect(.degrees(label.spinning.contains(part.provider) ? label.angle : 0))
                    if part.values.isEmpty {
                        Text("–").foregroundStyle(base)
                    } else {
                        HStack(spacing: 0) {
                            ForEach(Array(part.values.enumerated()), id: \.offset) { index, value in
                                if index > 0 { Text("/").foregroundStyle(base) }
                                Text("\(value.left)").foregroundStyle(color(value.level))
                            }
                        }
                    }
                }
                .font(.system(size: 13, weight: .medium).monospacedDigit())
            }
            if label.hasUpdate {
                Image(systemName: "arrow.down.to.line.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(base)
            }
        }
        .padding(.horizontal, 1)
        let renderer = ImageRenderer(content: content)
        renderer.scale = label.scale
        guard let image = renderer.nsImage else { return nil }
        image.isTemplate = !needsColor
        return image
    }
}
