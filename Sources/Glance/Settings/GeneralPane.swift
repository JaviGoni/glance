import ServiceManagement
import SwiftUI

struct GeneralPane: View {
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var settings = AppSettings.shared
        VStack(alignment: .leading, spacing: 8) {
            SettingsSection(title: tr("Barra de menú", "Menu bar")) {
                SettingsRow(title: tr("Mostrar en la barra de menú", "Show in the menu bar"),
                            detail: tr("Qué porcentajes aparecen junto a cada logo.", "Which percentages appear next to each logo."),
                            symbol: "menubar.rectangle", color: .blue) {
                    Picker("", selection: $settings.menuBarMode) {
                        ForEach(MenuBarMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: tr("Atajo para abrir el panel", "Shortcut to open the panel"),
                            detail: tr("Funciona desde cualquier app.", "Works from any app."),
                            symbol: "keyboard", color: .gray) {
                    Picker("", selection: $settings.shortcut) {
                        ForEach(PanelShortcut.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }

            SettingsSection(title: tr("Inicio", "Startup")) {
                SettingsRow(title: tr("Abrir al iniciar sesión", "Open at login"),
                            detail: tr("Glance arranca sola al encender el Mac.", "Glance starts by itself when you log in."),
                            symbol: "power", color: .green) {
                    Toggle("", isOn: $openAtLogin).labelsHidden()
                        .onChange(of: openAtLogin) { _, enabled in
                            do {
                                if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                openAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
            }
        }
    }
}
