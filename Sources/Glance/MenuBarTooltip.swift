import AppKit
import SwiftUI

/// Hover description for the status item. The system tooltip (`toolTip`) is cancelled every time
/// the button's image changes, and the spinning logo changes it 8 times a second, so Glance shows
/// its own small window instead.
@MainActor
final class MenuBarTooltip: NSResponder {
    private let window: NSPanel
    private weak var button: NSStatusBarButton?
    private let text: () -> String
    private let isBlocked: () -> Bool
    private var pending: Task<Void, Never>?

    /// `text` is read when the tooltip appears; `isBlocked` (e.g. the panel is open) keeps it hidden.
    init(button: NSStatusBarButton, text: @escaping () -> String, isBlocked: @escaping () -> Bool) {
        self.button = button
        self.text = text
        self.isBlocked = isBlocked
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        super.init()
        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                              owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseEntered(with event: NSEvent) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.show()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hide()
    }

    func hide() {
        pending?.cancel()
        pending = nil
        window.orderOut(nil)
    }

    private func show() {
        guard !isBlocked(), let button, let buttonWindow = button.window else { return }
        let host = NSHostingView(rootView: TooltipBubble(text: text()))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        var x = buttonRect.midX - size.width / 2
        if let visible = buttonWindow.screen?.visibleFrame {
            x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        }
        window.setFrame(NSRect(x: x, y: buttonRect.minY - size.height - 4, width: size.width, height: size.height), display: true)
        window.orderFront(nil)
    }
}

private struct TooltipBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }
}
