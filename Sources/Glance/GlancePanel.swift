import AppKit
import SwiftUI

/// Borderless, fully transparent panel under the status item. The SwiftUI content draws its own
/// background (Liquid Glass on macOS 27+, a popover material before), so nothing opaque sits behind it.
@MainActor
final class GlancePanel: NSPanel {
    /// Screen y of the panel's top edge while shown, so content growing or shrinking keeps it pinned.
    private var anchorTop: CGFloat?
    private var outsideClickMonitor: Any?
    private var keyMonitor: Any?

    init<Content: View>(rootView: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = [.preferredContentSize]
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = .clear
        contentViewController = controller
    }

    override var canBecomeKey: Bool { true }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var rect = frameRect
        if let anchorTop { rect.origin.y = anchorTop - rect.height }
        super.setFrame(rect, display: flag)
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window, let view = contentViewController?.view else { return }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let size = view.fittingSize
        var x = buttonRect.midX - size.width / 2
        if let visible = screen?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        anchorTop = buttonRect.minY - 6
        setFrame(NSRect(x: x, y: 0, width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    /// Set on every dismiss; clicking the status item also resigns key, which must not reopen the panel.
    private(set) var lastDismissed = Date.distantPast

    func dismiss() {
        if isVisible { lastDismissed = Date() }
        orderOut(nil)
        anchorTop = nil
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        outsideClickMonitor = nil
        keyMonitor = nil
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }
}

/// Classic popover material for macOS 26 and older.
struct PopoverMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
