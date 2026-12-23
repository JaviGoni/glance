import AppKit
import SwiftUI

/// First-launch screen: checks Claude Code and Codex and says how to fix a provider that's set up
/// but signed out. Not having one at all is normal: Glance only shows the providers you have.
struct WelcomeView: View {
    @Environment(UsageStore.self) private var store
    let onClose: () -> Void
    @State private var checking = false

    static let showRequest = Notification.Name("GlanceShowWelcome")

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                        Text(tr("Te damos la bienvenida a Glance", "Welcome to Glance")).font(.system(size: 22, weight: .bold))
                        Text(tr("Glance funciona con Claude Code, con Codex o con los dos. Solo verás los que tengas en este Mac.",
                                "Glance works with Claude Code, Codex, or both. You'll only see the ones you have on this Mac."))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)

                    ForEach(AppSettings.shared.providerOrder, id: \.self) { provider in
                        ProviderCheck(provider: provider, status: status(for: provider))
                    }

                    if !checking, !store.isRefreshing, noneAvailable {
                        Label(tr("Glance necesita Claude Code o Codex para funcionar. Instala al menos uno con los comandos de arriba y pulsa Comprobar de nuevo.",
                                 "Glance needs Claude Code or Codex to work. Install at least one with the commands above and press Check again."),
                              systemImage: "info.circle")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
            }

            HStack {
                // Only while something still needs fixing; when every provider is ready (or hidden) it goes away.
                if checking || needsAttention || noneAvailable {
                    Button(tr("Comprobar de nuevo", "Check again")) {
                        Task {
                            checking = true
                            store.discoverNewFolders()
                            await store.refresh()
                            checking = false
                        }
                    }
                    .disabled(checking)
                }
                Spacer()
                Button(tr("Empezar", "Get started"), action: onClose)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .frame(width: 520, height: 600)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    /// Some provider is set up but can't be read yet. A provider you don't have doesn't count.
    private var needsAttention: Bool {
        AppSettings.shared.providerOrder.contains { provider in
            switch status(for: provider) {
            case .needsLogin, .needsCLI: true
            default: false
            }
        }
    }

    /// Neither provider is present (or the ones present are hidden).
    private var noneAvailable: Bool {
        AppSettings.shared.providerOrder.allSatisfy { provider in
            switch status(for: provider) {
            case .notInstalled, .hidden: true
            default: false
            }
        }
    }

    private func status(for provider: Provider) -> ProviderStatus {
        if AppSettings.shared.hiddenProviders.contains(provider) { return .hidden }
        if checking || store.isRefreshing { return .checking } // each account shows its own loading
        let accounts = store.accounts.filter { $0.provider == provider && $0.enabled }
        let snapshots = accounts.compactMap { store.snapshots[$0.id] }
        if let ready = snapshots.first(where: { !$0.windows.isEmpty && $0.problem?.needsLogin != true }) {
            return .ready(email: ready.email)
        }
        // Signed out and without the command line tool to sign in (e.g. Claude used only from its app).
        if snapshots.contains(where: { $0.problem?.needsLogin == true }) { return Self.isInstalled(provider) ? .needsLogin : .needsCLI }
        // Signed in, just not used for a while: the panel says how to get the numbers back.
        if let idle = snapshots.first(where: { $0.problem?.needsUser == true }) { return .ready(email: idle.email) }
        if accounts.isEmpty { return Self.isInstalled(provider) ? .needsLogin : .notInstalled }
        return snapshots.isEmpty ? .checking : .needsLogin
    }

    /// The command line tool in its usual places. Having only the ChatGPT app doesn't count: if Codex
    /// was used there, its `~/.codex` folder exists and shows up as an account instead.
    static func isInstalled(_ provider: Provider) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths: [String] = switch provider {
        case .claude: ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
        case .codex: ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex"]
        }
        return paths.contains { FileManager.default.fileExists(atPath: $0) }
    }
}

enum ProviderStatus {
    case checking, ready(email: String?), needsLogin, needsCLI, notInstalled, hidden
}

private struct ProviderCheck: View {
    let provider: Provider
    let status: ProviderStatus

    /// Same card as Ajustes → Cuentas: header (logo, name, status), then the explanation and the
    /// command below a divider, with the same paddings.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ProviderTile(provider: provider)
                Text(provider.title).font(.system(size: 14, weight: .semibold))
                Spacer()
                badge
            }
            .padding(.horizontal, 14).padding(.vertical, 12)

            if help != nil || command != nil || showsHideButton {
                Divider().padding(.leading, 14)
                VStack(alignment: .leading, spacing: 10) {
                    if let help {
                        Text(LocalizedStringKey(help)).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let command {
                        HStack {
                            Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                                .lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            Spacer()
                            Button(tr("Copiar", "Copy"), systemImage: "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }
                            .controlSize(.small)
                        }
                    }
                    if showsHideButton {
                        Button(tr("No uso \(provider.title)", "I don't use \(provider.title)")) {
                            AppSettings.shared.hiddenProviders.insert(provider)
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var badge: some View {
        switch status {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(tr("Comprobando…", "Checking…")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        case let .ready(email):
            Label(email ?? tr("Listo", "Ready"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(.green).lineLimit(1)
        case .needsLogin, .needsCLI:
            Label(tr("Falta iniciar sesión", "Sign-in needed"), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.orange)
        case .notInstalled:
            Label(tr("No lo usas", "Not in use"), systemImage: "minus.circle")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case .hidden:
            Label(tr("Oculto", "Hidden"), systemImage: "eye.slash")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private var help: String? {
        switch (provider, status) {
        case (.claude, .needsLogin):
            return tr("Abre la Terminal, ejecuta este comando y escribe `/login` para entrar con tu cuenta de claude.ai. Si es una versión antigua, ejecuta antes `claude update`.",
                      "Open Terminal, run this command and type `/login` to sign in with your claude.ai account. If it's an old version, run `claude update` first.")
        case (.claude, .needsCLI):
            return tr("Glance necesita el comando `claude` para leer tu uso, aunque uses Claude desde su app. Instálalo con este comando; luego ejecuta `claude` y escribe `/login`.",
                      "Glance needs the `claude` command to read your usage, even if you use Claude from its app. Install it with this command, then run `claude` and type `/login`.")
        case (.claude, .notInstalled):
            return tr("Si no lo usas, no pasa nada: no aparecerá en el panel. Si quieres usarlo, instálalo con este comando y luego ejecuta `claude` y escribe `/login`.",
                      "If you don't use it, that's fine: it won't appear in the panel. To use it, install it with this command, then run `claude` and type `/login`.")
        case (.codex, .needsLogin):
            return tr("Abre la Terminal y ejecuta este comando para entrar con tu cuenta de ChatGPT.",
                      "Open Terminal and run this command to sign in with your ChatGPT account.")
        case (.codex, .needsCLI):
            return tr("Glance necesita el comando `codex` para volver a iniciar sesión. Instálalo con este comando y luego ejecuta `codex login`.",
                      "Glance needs the `codex` command to sign in again. Install it with this command, then run `codex login`.")
        case (.codex, .notInstalled):
            return tr("Si no lo usas, no pasa nada: no aparecerá en el panel. Si quieres usarlo, úsalo desde la app de ChatGPT o instálalo con este comando y ejecuta `codex login`.",
                      "If you don't use it, that's fine: it won't appear in the panel. To use it, use it from the ChatGPT app or install it with this command and run `codex login`.")
        case (_, .hidden):
            return tr("No aparecerá en el panel. Puedes volver a mostrarlo en Ajustes → General → Proveedores.",
                      "It won't appear in the panel. You can show it again in Settings → General → Providers.")
        default:
            return nil
        }
    }

    private var command: String? {
        switch (provider, status) {
        case (.claude, .needsLogin): "claude"
        case (.claude, .notInstalled), (.claude, .needsCLI): "curl -fsSL https://claude.ai/install.sh | bash"
        case (.codex, .needsLogin): "codex login"
        case (.codex, .notInstalled), (.codex, .needsCLI): "npm install -g @openai/codex"
        default: nil
        }
    }

    /// Only for a provider that's set up but signed out; one you don't have already stays out of the panel.
    private var showsHideButton: Bool {
        switch status {
        case .needsLogin, .needsCLI: true
        default: false
        }
    }
}
