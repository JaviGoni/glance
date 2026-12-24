import SwiftUI

struct NotificationsPane: View {
    var body: some View {
        @Bindable var settings = AppSettings.shared
        VStack(alignment: .leading, spacing: 8) {

            SettingsSection(title: tr("Umbrales", "Thresholds"),
                            footer: tr("Una cuenta puede tener los suyos, en Cuentas.", "An account can have its own, in Accounts.")) {
                SettingsRow(title: tr("Naranja", "Orange"),
                            detail: tr("La barra se pone naranja cuando queda un \(settings.thresholds.orange) %. Notificarme al llegar.",
                                       "The bar turns orange at \(settings.thresholds.orange) % left. Notify me when it gets there."),
                            symbol: "exclamationmark.triangle", color: .orange) {
                    VStack(alignment: .trailing, spacing: 6) {
                        Toggle("", isOn: $settings.lowAlerts).labelsHidden()
                        ThresholdSlider(value: $settings.thresholds.orange, range: Thresholds.orangeRange, tint: .orange)
                    }
                }
                SettingsRow(title: tr("Rojo", "Red"),
                            detail: tr("La barra se pone roja cuando queda un \(settings.thresholds.red) %. Notificarme al llegar.",
                                       "The bar turns red at \(settings.thresholds.red) % left. Notify me when it gets there."),
                            symbol: "exclamationmark.octagon", color: .red) {
                    VStack(alignment: .trailing, spacing: 6) {
                        Toggle("", isOn: $settings.redAlerts).labelsHidden()
                        ThresholdSlider(value: $settings.thresholds.red, range: settings.thresholds.redRange, tint: .red)
                    }
                }
            }

            SettingsSection(title: tr("Otras notificaciones", "Other notifications"),
                            footer: tr("Para silenciar una cuenta concreta, ve a Cuentas.", "To mute a specific account, go to Accounts.")) {
                SettingsRow(title: tr("Si a este ritmo me quedaré sin margen", "If I'll run out at this pace"),
                            detail: tr("Como mucho uno cada 5 horas y uno por semana.", "At most one every 5 hours and one per week."),
                            symbol: "timer", color: .purple) {
                    Toggle("", isOn: $settings.paceAlerts).labelsHidden()
                }
                SettingsRow(title: tr("Cuando un límite bajo se reinicia", "When a low limit resets"),
                            detail: tr("\"Vuelves a tener el 100 % de las 5 horas\".", "\"You're back to 100 % of the 5-hour limit\"."),
                            symbol: "arrow.clockwise", color: .green) {
                    Toggle("", isOn: $settings.resetAlerts).labelsHidden()
                }
                SettingsRow(title: tr("Si una sesión caduca o se pierde", "If a session expires or is lost"),
                            detail: tr("En Claude, también un día antes de que caduque.",
                                       "For Claude, also one day before it expires."),
                            symbol: "bolt.horizontal.circle", color: .red) {
                    Toggle("", isOn: $settings.connectionAlerts).labelsHidden()
                }
                SettingsRow(title: tr("Cuando haya una nueva versión de Glance", "When there's a new version of Glance"),
                            symbol: "arrow.down.circle", color: .blue) {
                    Toggle("", isOn: $settings.updateAlerts).labelsHidden()
                }
                SettingsRow(title: tr("Resumen diario", "Daily summary"),
                            detail: tr("\"Hoy empiezas con un 64 % de la semana; ayer gastaste un 12 %\".",
                                       "\"You start today with 64 % of the week; yesterday you used 12 %\"."),
                            symbol: "sun.max", color: .yellow) {
                    Picker("", selection: $settings.dailySummaryHour) {
                        Text(tr("No recibirlo", "Off")).tag(Int?.none)
                        ForEach(AppSettings.dailySummaryHours, id: \.self) { Text(String(format: "%02d:00", $0)).tag(Int?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}
