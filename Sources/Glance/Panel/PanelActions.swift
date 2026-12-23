import SwiftUI

/// Refresh, Settings and Quit at the bottom of the panel, with their shortcuts.
struct MenuActions: View {
    @Environment(UsageStore.self) private var store
    let style: PanelStyle
    let onOpenAccounts: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuButton(title: tr("Actualizar ahora", "Refresh now"), symbol: "arrow.clockwise", shortcut: "R", style: style) {
                Task { await store.refresh(force: true) }
            }
            .keyboardShortcut("r")
            MenuButton(title: tr("Ajustes…", "Settings…"), symbol: "gearshape", shortcut: ",", style: style, action: onOpenAccounts)
                .keyboardShortcut(",")
            MenuButton(title: tr("Salir de Glance", "Quit Glance"), symbol: "power", shortcut: "Q", style: style, action: onQuit)
                .keyboardShortcut("q")
        }
        .padding(.horizontal, style.isGlass ? 0 : -6)
    }
}

private struct MenuButton: View {
    let title: String
    let symbol: String
    let shortcut: String
    let style: PanelStyle
    let action: () -> Void
    @State private var hovering = false

    /// Same icon column width for every row, so the texts line up.
    private static let iconWidth: CGFloat = 18

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: Self.iconWidth)
                Text(title)
                Spacer()
                Text("⌘\(shortcut)").foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(hovering ? Color.primary.opacity(style.hoverOpacity) : .clear,
                        in: RoundedRectangle(cornerRadius: style.buttonCornerRadius))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
