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

            UpdateSection()
        }
    }
}

/// Current version and the button to look for a new one or install it.
private struct UpdateSection: View {
    var body: some View {
        let updater = Updater.shared
        SettingsSection(title: tr("Actualizaciones", "Updates"),
                        footer: tr("Se comprueba una vez al día. También puedes [descargarla de GitHub](\(UpdateRelease.pageURL.absoluteString)).",
                                   "Checked once a day. You can also [download it from GitHub](\(UpdateRelease.pageURL.absoluteString)).")) {
            SettingsRow(title: updater.available.map { tr("\($0.title(currentVersion: appShortVersion)) disponible",
                                                          "\($0.title(currentVersion: appShortVersion)) available") } ?? appVersionText,
                        detail: detail(updater), symbol: "arrow.down.circle", color: .blue) {
                if case let .downloading(fraction) = updater.phase {
                    ProgressView(value: fraction).frame(width: 120)
                } else if updater.isBusy {
                    ProgressView().controlSize(.small)
                } else if updater.available != nil {
                    Button(tr("Instalar", "Install")) { Task { await updater.install() } }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(tr("Buscar", "Check")) { Task { await updater.check() } }
                }
            }
        }
    }

    private func detail(_ updater: Updater) -> String {
        switch updater.phase {
        case .checking: return tr("Buscando…", "Checking…")
        case let .downloading(fraction):
            let percent = Int((fraction * 100).rounded())
            return tr("Descargando… \(percent) %", "Downloading… \(percent) %")
        case .installing: return tr("Instalando. Glance se reabrirá sola.", "Installing. Glance will reopen by itself.")
        case let .failed(message): return message
        case .idle:
            if updater.available != nil { return tr("Glance se cerrará y se reabrirá actualizada.", "Glance will quit and reopen, updated.") }
            return updater.lastCheck == nil ? tr("Todavía no se ha comprobado.", "Not checked yet.")
                                            : tr("Tienes la última versión.", "You have the latest version.")
        }
    }
}
