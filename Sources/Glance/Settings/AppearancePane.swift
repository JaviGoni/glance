import SwiftUI

struct AppearancePane: View {
    var body: some View {
        @Bindable var settings = AppSettings.shared
        VStack(alignment: .leading, spacing: 8) {
            SettingsSection(title: tr("Barra de menú", "Menu bar")) {
                SettingsRow(title: tr("Color en la barra de menú", "Color in the menu bar"),
                            detail: tr("Los números se ponen naranjas o rojos igual que las barras del panel.",
                                       "Numbers turn orange or red like the panel bars."),
                            symbol: "paintbrush", color: .orange) {
                    Toggle("", isOn: $settings.coloredMenuBar).labelsHidden()
                }
                SettingsRow(title: tr("Animar el logo mientras trabajan", "Animate the logo while working"),
                            detail: tr("El logo de Claude o de Codex gira mientras están generando una respuesta.",
                                       "The Claude or Codex logo spins while it's generating a response."),
                            symbol: "rays", color: .purple) {
                    Toggle("", isOn: $settings.animateWhenWorking).labelsHidden()
                }
            }
            SettingsSection(title: tr("Panel", "Panel")) {
                SettingsRow(title: tr("Usar Liquid Glass", "Use Liquid Glass"),
                            detail: AppSettings.liquidGlassAvailable
                                ? tr("Panel de cristal transparente. Desactívalo para el diseño clásico.",
                                     "Clear glass panel. Turn it off for the classic design.")
                                : tr("Requiere macOS 27.", "Requires macOS 27."),
                            symbol: "sparkles", color: .cyan) {
                    Toggle("", isOn: $settings.useLiquidGlass).labelsHidden()
                        .disabled(!AppSettings.liquidGlassAvailable)
                }
                SettingsRow(title: tr("Uso de los últimos 7 días", "Last 7 days of usage"),
                            detail: tr("Gráfica pequeña con lo que gastaste cada día del límite semanal.",
                                       "Small chart of how much of the weekly limit you used each day."),
                            symbol: "chart.bar", color: .indigo) {
                    Toggle("", isOn: $settings.showWeekHistory).labelsHidden()
                }
                SettingsRow(title: tr("Mostrar el reinicio", "Show the reset"),
                            detail: tr("Hora a la que se reinicia cada límite, cuánto falta o las dos cosas.",
                                       "When each limit resets, how long until then, or both."),
                            symbol: "clock", color: .blue) {
                    Picker("", selection: $settings.resetDisplay) {
                        ForEach(ResetDisplay.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: tr("Panel compacto", "Compact panel"),
                            detail: tr("Solo las barras: sin modelo, previsión, gráfica ni reinicios disponibles.",
                                       "Just the bars: no model, forecast, chart or available resets."),
                            symbol: "rectangle.compress.vertical", color: .gray) {
                    Toggle("", isOn: $settings.compactPanel).labelsHidden()
                }
            }
        }
    }
}
