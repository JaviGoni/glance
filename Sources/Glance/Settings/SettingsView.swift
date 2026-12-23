import SwiftUI

/// Which settings pane is showing; shared so the app can open a pane directly (e.g. What's New).
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    var pane: SettingsPane = .general
}

/// Settings window drawn to match Xcode's: a floating rounded sidebar on the left, a white detail
/// area with the pane title at traffic-light height, and borderless gray cards of rows.
struct SettingsView: View {
    @Bindable private var navigation = SettingsNavigation.shared

    var body: some View {
        let pane = navigation.pane
        HStack(spacing: 0) {
            Sidebar(selection: $navigation.pane)
                .frame(width: 200)
                .padding(8)

            VStack(alignment: .leading, spacing: 0) {
                // Same height as the unified title bar, so the title lines up with the traffic lights.
                // Opaque, so content scrolling up disappears under it instead of overlapping the title.
                Text(pane.title)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52, alignment: .leading)
                    .padding(.horizontal, 20)
                    .background(Color(nsColor: .controlBackgroundColor))

                ScrollView {
                    Group {
                        switch pane {
                        case .general: GeneralPane()
                        case .appearance: AppearancePane()
                        case .alerts: NotificationsPane()
                        case .accounts: AccountsPane()
                        case .stats: StatsPane()
                        case .whatsNew: WhatsNewPane()
                        case .about: AboutPane()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // The hosting controller has no safe-area regions, so this frame is the whole window,
        // title bar included: the sidebar runs under the traffic lights as in Xcode.
        .frame(width: 800, height: 580)
        .background(Color(nsColor: .controlBackgroundColor))
        .toggleStyle(.switch)
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, alerts, accounts, stats, whatsNew, about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: tr("General", "General")
        case .appearance: tr("Apariencia", "Appearance")
        case .alerts: tr("Notificaciones", "Notifications")
        case .accounts: tr("Cuentas", "Accounts")
        case .stats: tr("Estadísticas", "Statistics")
        case .whatsNew: tr("Novedades", "What's New")
        case .about: tr("Acerca de", "About")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .alerts: "bell"
        case .accounts: "person.2"
        case .stats: "chart.xyaxis.line"
        case .whatsNew: "sparkles"
        case .about: "info.circle"
        }
    }
}

struct Sidebar: View {
    @Binding var selection: SettingsPane

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPane.allCases) { pane in
                SidebarRow(pane: pane, isSelected: pane == selection) { selection = pane }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 52) // below the traffic lights
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(SidebarBackground())
    }
}

struct SidebarRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 20)
                Text(pane.title)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Apple's inset sidebar: a soft gray rounded panel with no outline (glass adds an edge highlight).
struct SidebarBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
