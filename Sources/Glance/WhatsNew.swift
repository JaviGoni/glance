import SwiftUI

/// What the Novedades pane shows: what's new in the installed version, then everything Glance does.
/// Before publishing a version, add its entry to `versions`: without one, the pane doesn't open.
enum Changelog {
    struct Item {
        let symbol: String
        let color: Color
        let title: String
        let detail: String
    }

    struct Entry {
        let version: String
        let items: [Item]
    }

    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

    /// True once per version, the first time it opens, if that version has news. A new build of the
    /// same version doesn't count.
    @MainActor
    static func shouldShowOnLaunch(defaults: UserDefaults = .standard, version: String = appShortVersion) -> Bool {
        let last = defaults.string(forKey: DefaultsKey.lastSeenVersion)
        defaults.set(version, forKey: DefaultsKey.lastSeenVersion)
        return last != version && news(for: version) != nil
    }

    @MainActor
    static func news(for version: String) -> Entry? {
        versions.first { $0.version == version }
    }

    /// Only features people will notice, newest version first. No fixes or internal changes.
    @MainActor
    static var versions: [Entry] {
        [
            Entry(version: "0.6", items: [
                Item(symbol: "arrow.down.to.line.circle", color: .blue,
                     title: tr("Aviso en la barra de menú", "Notice in the menu bar"),
                     detail: tr("Un icono junto a los números indica que hay una nueva versión.",
                                "An icon next to the numbers shows there's a new version.")),
                Item(symbol: "dial.low", color: .orange,
                     title: tr("Umbrales por cuenta", "Thresholds per account"),
                     detail: tr("Cada cuenta puede tener su propio naranja y rojo, en Cuentas.",
                                "Each account can have its own orange and red, in Accounts.")),
                Item(symbol: "person.crop.circle.badge.minus", color: .red,
                     title: tr("Quitar cuentas", "Remove accounts"),
                     detail: tr("Quita de Glance las que ya no uses, sin cerrar su sesión.",
                                "Remove the ones you no longer use from Glance, without signing out.")),
                Item(symbol: "arrow.clockwise", color: .green,
                     title: tr("Datos recientes", "Fresh numbers"),
                     detail: tr("Glance actualiza los límites al abrir el panel.",
                                "Glance refreshes the limits when you open the panel.")),
            ]),
            Entry(version: "0.5", items: [
                Item(symbol: "arrow.down.circle", color: .blue,
                     title: tr("Progreso al actualizar", "Update progress"),
                     detail: tr("Una barra muestra cómo va la descarga de cada nueva versión.",
                                "A bar shows how each new version's download is going.")),
                Item(symbol: "bubble.left.and.text.bubble.right", color: .orange,
                     title: tr("Tus comentarios", "Your feedback"),
                     detail: tr("Informa de un problema o propón una idea desde Acerca de.",
                                "Report a problem or suggest an idea from About.")),
                Item(symbol: "dollarsign.circle", color: .green,
                     title: tr("Precios al día", "Up-to-date prices"),
                     detail: tr("El coste estimado usa los precios más recientes sin tener que actualizar Glance.",
                                "Estimated costs use the latest prices without having to update Glance.")),
            ]),
        ]
    }

    /// Everything Glance does, as one list with related things merged.
    @MainActor
    static var features: [Item] {
        [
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
                 detail: tr("Umbrales naranja y rojo, también por cuenta, reinicios, ritmo, sesiones que caducan y un resumen cada mañana.",
                            "Orange and red thresholds, also per account, resets, pace, expiring sessions, and a summary every morning.")),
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
        ]
    }
}

/// Novedades pane in Settings: a card with what's new in this version, if anything, and one with
/// everything Glance includes.
struct WhatsNewPane: View {
    var version = appShortVersion

    var body: some View {
        let news = Changelog.news(for: version)
        VStack(alignment: .leading, spacing: 8) {
            if let news {
                SettingsSection(title: tr("Nuevo en Glance \(version)", "New in Glance \(version)")) { rows(news.items) }
            }
            SettingsSection(title: news == nil ? "Glance \(version)" : tr("Todo lo que incluye", "Everything it includes")) {
                rows(Changelog.features)
            }
        }
    }

    private func rows(_ items: [Changelog.Item]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            SettingsRow(title: item.title, detail: item.detail, symbol: item.symbol, color: item.color) { EmptyView() }
        }
    }
}
