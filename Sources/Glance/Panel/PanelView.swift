import SwiftUI

/// Panel under the menu bar icon: one clear Liquid Glass sheet on macOS 27+, a popover material
/// before (or with Liquid Glass turned off). Both use the same rows, sized by `PanelStyle`.
struct MenuView: View {
    let onOpenAccounts: () -> Void
    let onQuit: () -> Void

    var body: some View {
        if #available(macOS 27, *), AppSettings.shared.useLiquidGlass {
            PanelContent(style: .glass, onOpenAccounts: onOpenAccounts, onQuit: onQuit)
                .modifier(GlassBackground())
        } else {
            PanelContent(style: .classic, onOpenAccounts: onOpenAccounts, onQuit: onQuit)
                .background(PopoverMaterial())
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
        }
    }
}

private struct PanelContent: View {
    @Environment(UsageStore.self) private var store
    let style: PanelStyle
    let onOpenAccounts: () -> Void
    let onQuit: () -> Void

    var body: some View {
        let providers = AppSettings.shared.providerOrder.filter { !store.accounts(for: $0).isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(tr("Disponible", "Available")).font(.system(size: style.headerSize, weight: .semibold))
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.mini) }
            }
            .padding(.bottom, style.dividerPadding)

            ForEach(providers, id: \.self) { provider in
                ProviderBlock(provider: provider, accounts: store.accounts(for: provider), style: style)
                PanelDivider(style: style)
            }
            if providers.isEmpty {
                Text(tr("No hay cuentas. Añade una carpeta en Ajustes…", "No accounts. Add a folder in Settings…"))
                    .foregroundStyle(.secondary)
                PanelDivider(style: style)
            }

            MenuActions(style: style, onOpenAccounts: onOpenAccounts, onQuit: onQuit)
        }
        .padding(style.padding)
        .frame(width: style.width)
    }
}

private struct PanelDivider: View {
    let style: PanelStyle

    var body: some View {
        Rectangle()
            .fill(.primary.opacity(0.12))
            .frame(height: 1)
            .padding(.vertical, style.dividerPadding)
    }
}

/// Clear glass with a soft, mode-matched dimming layer under it, so busy windows behind don't eat
/// the text's contrast (Apple's advice for clear glass). Which window is behind can't be known
/// without screen recording permission, so the layer is constant rather than adaptive.
private struct GlassBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 27, *) {
            content
                .background(colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.28),
                            in: .rect(cornerRadius: 24))
                .glassEffect(.clear, in: .rect(cornerRadius: 24))
                .padding(1)
        } else {
            content
        }
    }
}
