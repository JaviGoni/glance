import SwiftUI

/// Refresh, Settings and Quit at the bottom of the panel, with their shortcuts.
struct MenuActions: View {
    @Environment(UsageStore.self) private var store
    let style: PanelStyle
    let onOpenAccounts: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UpdateButton(style: style)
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

/// Only while there's a new version: installs it, showing progress or what went wrong.
private struct UpdateButton: View {
    let style: PanelStyle

    var body: some View {
        let updater = Updater.shared
        if let release = updater.available {
            let name = release.title(currentVersion: appShortVersion)
            if case let .downloading(fraction) = updater.phase {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").frame(width: MenuButton.iconWidth)
                    Text(tr("Descargando \(name)", "Downloading \(name)"))
                        .fixedSize()
                    ProgressView(value: fraction)
                    Text("\(Int((fraction * 100).rounded())) %")
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
            } else if updater.phase == .installing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).frame(width: MenuButton.iconWidth)
                    Text(tr("Instalando \(name)…", "Installing \(name)…"))
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
            } else {
                MenuButton(title: tr("Instalar \(name)", "Install \(name)"), symbol: "arrow.down.circle.fill", style: style) {
                    Task { await updater.install() }
                }
                .fontWeight(.semibold)
                if case let .failed(message) = updater.phase {
                    Text(message)
                        .font(.system(size: style.detailSize)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, MenuButton.iconWidth + 14)
                        .padding(.bottom, 4)
                }
            }
        }
    }
}

private struct MenuButton: View {
    let title: String
    let symbol: String
    var shortcut: String? = nil
    let style: PanelStyle
    let action: () -> Void
    @State private var hovering = false

    /// Same icon column width for every row, so the texts line up.
    static let iconWidth: CGFloat = 18

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: Self.iconWidth)
                Text(title)
                Spacer()
                if let shortcut { Text("⌘\(shortcut)").foregroundStyle(.tertiary) }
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
