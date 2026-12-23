import SwiftUI

/// Changes per build, newest first, grouped by version in the Novedades pane.
/// Add an entry (and bump BUILD_NUMBER) with every change.
enum Changelog {
    struct Item {
        let symbol: String
        let color: Color
        let title: String
        let detail: String
    }

    struct Entry {
        let version: String
        let build: Int
        let items: [Item]
    }


    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

    /// True once, when this build brings a changelog entry newer than the last build seen;
    /// builds without user-facing news don't open the pane.
    @MainActor
    static func shouldShowOnLaunch() -> Bool {
        let last = UserDefaults.standard.integer(forKey: DefaultsKey.lastSeenBuild)
        UserDefaults.standard.set(currentBuild, forKey: DefaultsKey.lastSeenBuild)
        return entries.contains { $0.build > last }
    }

    /// While Glance is in beta, everything is one list: what 1.0 will include, related things merged.
    @MainActor
    static var entries: [Entry] {
        [
            Entry(version: "beta", build: 22, items: [
                Item(symbol: "gauge.with.dots.needle.67percent", color: .blue,
                     title: tr("Claude y Codex en la barra de menú", "Claude and Codex in the menu bar"),
                     detail: tr("Lo que te queda de las 5 horas y de la semana, con varias cuentas, colores y el logo animado mientras trabajan.",
                                "What's left of the 5 hours and the week, with several accounts, colors, and the logo animated while they work.")),
                Item(symbol: "timer", color: .purple,
                     title: tr("Previsión de ritmo", "Pace forecast"),
                     detail: tr("A qué hora te quedarás sin margen si sigues así, y cuánto gastaste cada día.",
                                "When you'll run out if you keep going, and how much you used each day.")),
                Item(symbol: "bell.badge", color: .red,
                     title: tr("Notificaciones", "Notifications"),
                     detail: tr("Umbrales naranja y rojo, reinicios, ritmo, sesiones que caducan y un resumen cada mañana.",
                                "Orange and red thresholds, resets, pace, expiring sessions, and a summary every morning.")),
                Item(symbol: "chart.xyaxis.line", color: .indigo,
                     title: tr("Estadísticas", "Statistics"),
                     detail: tr("Historial de 7 o 30 días, comparativa semanal, desglose de Claude, tokens y coste, créditos y sesiones activas.",
                                "7- or 30-day history, weekly comparison, Claude breakdown, tokens and cost, credits, and active sessions.")),
                Item(symbol: "slider.horizontal.3", color: .cyan,
                     title: tr("A tu gusto", "Your way"),
                     detail: tr("Liquid Glass o diseño clásico, cuenta atrás, panel compacto, orden y proveedores ocultos.",
                                "Liquid Glass or classic design, countdown, compact panel, order, and hidden providers.")),
                Item(symbol: "arrow.down.circle", color: .blue,
                     title: tr("Actualizaciones", "Updates"),
                     detail: tr("Glance te avisa cuando hay una nueva versión y la instala con un clic.",
                                "Glance tells you when there's a new version and installs it with one click.")),
                Item(symbol: "hand.wave", color: .green,
                     title: tr("Bienvenida", "Welcome"),
                     detail: tr("Comprueba que Claude Code y Codex están listos y te dice cómo arreglarlo si no.",
                                "Checks that Claude Code and Codex are ready and tells you how to fix it if not.")),
            ]),
        ]
    }
}

/// Novedades pane in Settings: one card with everything Glance includes, headed by the app's
/// current version (the same one Acerca de shows).
struct WhatsNewPane: View {
    var body: some View {
        SettingsSection(title: "Glance \(appShortVersion)") {
            ForEach(Changelog.entries, id: \.build) { entry in
                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                    SettingsRow(title: item.title, detail: item.detail, symbol: item.symbol, color: item.color) {
                        EmptyView()
                    }
                }
            }
        }
    }
}
