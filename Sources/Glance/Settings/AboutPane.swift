import SwiftUI

struct AboutPane: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
            Text("Glance").font(.system(size: 22, weight: .bold))
            Text(appVersionText).font(.system(size: 13)).foregroundStyle(.secondary)

            SettingsSection(title: tr("Comentarios", "Feedback"),
                            footer: tr("Se abre un formulario de GitHub en el navegador, con tu versión de Glance y de macOS ya puestas. Necesitas una cuenta de GitHub y lo que envíes será público.",
                                       "Opens a GitHub form in your browser with your Glance and macOS versions filled in. You need a GitHub account, and what you send will be public.")) {
                row(.problem, title: tr("Algo no funciona", "Something isn't working"), symbol: "ladybug", color: .red,
                    button: tr("Informar…", "Report…"))
                row(.idea, title: tr("Tengo una idea", "I have an idea"), symbol: "lightbulb", color: .orange,
                    button: tr("Proponer…", "Suggest…"))
            }
            .padding(.top, 30)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func row(_ feedback: Feedback, title: String, symbol: String, color: Color, button: String) -> some View {
        SettingsRow(title: title, symbol: symbol, color: color) {
            Button(button) {
                NSWorkspace.shared.open(feedback.url(version: appShortVersion, build: Changelog.currentBuild))
            }
        }
    }
}
