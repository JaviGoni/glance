import SwiftUI

struct AccountsPane: View {
    @Environment(UsageStore.self) private var store
    @State private var message: String?

    var body: some View {
        @Bindable var store = store
        @Bindable var settings = AppSettings.shared
        VStack(alignment: .leading, spacing: 16) {
            // One card per provider: show/order it in the header, its accounts underneath.
            ForEach(Array(settings.providerOrder.enumerated()), id: \.element) { index, provider in
                ProviderAccountsCard(provider: provider, index: index, count: settings.providerOrder.count,
                                     binding: binding(for:))
            }

            Text(LocalizedStringKey(tr("El orden se aplica al panel y a la barra de menú. Un proveedor oculto sigue configurado, pero no aparece ni envía notificaciones. Para tener varias cuentas, usa `CLAUDE_CONFIG_DIR` o `CODEX_HOME`.",
                                       "The order applies to the panel and the menu bar. A hidden provider stays configured but doesn't appear or send notifications. For several accounts, use `CLAUDE_CONFIG_DIR` or `CODEX_HOME`.")))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)

            HStack {
                Button(tr("Añadir carpeta…", "Add folder…"), systemImage: "folder.badge.plus", action: addFolder)
                Button(tr("Buscar en ~", "Scan ~"), systemImage: "magnifyingglass") {
                    let before = store.accounts.count
                    store.discoverNewFolders(includingRemoved: true)
                    let added = store.accounts.count - before
                    message = tr("\(added) carpeta(s) nueva(s)", "\(added) new folder(s)")
                    Task { await store.refresh() }
                }
                Spacer()
                if let message { Text(message).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 2)
        }
    }

    /// Reads and writes the account with this id wherever it is now in the list (by id, not index,
    /// so reordering never points a field at the wrong account).
    private func binding(for account: AccountConfig) -> Binding<AccountConfig> {
        Binding(
            get: { store.accounts.first { $0.id == account.id } ?? account },
            set: { newValue in
                if let index = store.accounts.firstIndex(where: { $0.id == account.id }) { store.accounts[index] = newValue }
            }
        )
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.message = tr("Elige una carpeta de Claude Code o Codex (p. ej. ~/.claude-work)", "Choose a Claude Code or Codex folder (e.g. ~/.claude-work)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        message = store.addFolder(url) ? tr("Añadida", "Added")
            : tr("No parece una carpeta de Claude/Codex, o ya está añadida", "Doesn't look like a Claude/Codex folder, or it's already added")
    }
}

/// A provider and its accounts in one card, built like the other settings: a header that only
/// informs (logo, name, account and folder) and one labelled row per setting below it.
struct ProviderAccountsCard: View {
    @Environment(UsageStore.self) private var store
    let provider: Provider
    let index: Int
    let count: Int
    let binding: (AccountConfig) -> Binding<AccountConfig>

    var body: some View {
        @Bindable var settings = AppSettings.shared
        let accounts = store.accounts.filter { $0.provider == provider }
        let visible = !settings.hiddenProviders.contains(provider)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                MoveButtons(index: index, count: count) { offset in
                    var order = settings.providerOrder
                    order.swapAt(index, index + offset)
                    settings.providerOrder = order
                }
                ProviderTile(provider: provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.title).font(.system(size: 14, weight: .semibold))
                    Text(subtitle(accounts)).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)

            if !accounts.isEmpty {
                CardDivider()
                CardRow(title: accounts.count > 1 ? tr("Mostrar \(provider.title)", "Show \(provider.title)")
                                                  : tr("Mostrar en el panel", "Show in the panel")) {
                    Toggle("", isOn: Binding(
                        get: { visible },
                        set: { if $0 { settings.hiddenProviders.remove(provider) } else { settings.hiddenProviders.insert(provider) } }
                    ))
                    .labelsHidden()
                }
            }

            if accounts.count == 1, let account = accounts.first {
                AccountSettingRows(account: binding(account), showsVisibility: false)
                    .opacity(visible ? 1 : 0.45)
            } else {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { position, account in
                    CardDivider()
                    HStack(spacing: 12) {
                        MoveButtons(index: position, count: accounts.count) { store.moveAccount(account.id, by: $0) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.displayName(account)).font(.system(size: 13, weight: .medium))
                            Text(account.path).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                    AccountSettingRows(account: binding(account), showsVisibility: true)
                        .padding(.leading, 20)
                        .opacity(visible ? 1 : 0.45)
                }
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// "persona@example.com · ~/.claude", "2 cuentas" or "No tienes Codex en este Mac".
    private func subtitle(_ accounts: [AccountConfig]) -> String {
        switch accounts.count {
        case 0: return tr("No hay cuentas de \(provider.title).", "No \(provider.title) accounts.")
        case 1:
            let account = accounts[0]
            return [store.snapshots[account.id]?.email, account.path].compactMap { $0 }.joined(separator: " · ")
        default: return tr("\(accounts.count) cuentas", "\(accounts.count) accounts")
        }
    }
}

/// An account's own settings, one labelled row each: notifications, thresholds and (with several
/// accounts of the same provider) whether it shows.
struct AccountSettingRows: View {
    @Environment(UsageStore.self) private var store
    @Binding var account: AccountConfig
    let showsVisibility: Bool
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(spacing: 0) {
            if showsVisibility {
                CardDivider()
                CardRow(title: tr("Mostrar esta cuenta", "Show this account")) {
                    Toggle("", isOn: $account.enabled).labelsHidden()
                }
            }
            CardDivider()
            CardRow(title: tr("Notificaciones", "Notifications")) {
                Toggle("", isOn: Binding(get: { !account.muted }, set: { account.muted = !$0 })).labelsHidden()
            }
            CardDivider()
            CardRow(title: tr("Umbrales propios", "Its own thresholds")) {
                Toggle("", isOn: Binding(
                    get: { account.thresholds != nil },
                    set: { account.thresholds = $0 ? AppSettings.shared.thresholds : nil }
                )).labelsHidden()
            }
            if let thresholds = account.thresholds {
                let own = Binding(get: { account.thresholds ?? thresholds }, set: { account.thresholds = $0 })
                CardRow(title: tr("Naranja", "Orange")) {
                    ThresholdSlider(value: own.orange, range: Thresholds.orangeRange, tint: .orange)
                }
                CardRow(title: tr("Rojo", "Red")) {
                    ThresholdSlider(value: own.red, range: thresholds.redRange, tint: .red)
                }
            }
            CardDivider()
            CardRow(title: tr("Quitar de Glance", "Remove from Glance")) {
                Button(tr("Quitar…", "Remove…")) { confirmsRemoval = true }.controlSize(.small)
            }
            .alert(tr("¿Quitar \(store.displayName(account)) de Glance?", "Remove \(store.displayName(account)) from Glance?"),
                   isPresented: $confirmsRemoval) {
                Button(tr("Quitar", "Remove"), role: .destructive) { store.removeAccount(account.id) }
                Button(tr("Cancelar", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Se borra su historial en Glance. No cambia nada en \(account.path) ni se cierra tu sesión. Para recuperar la cuenta, pulsa Buscar en ~ o Añadir carpeta.",
                        "Its history in Glance is deleted. Nothing changes in \(account.path) and you stay signed in. To get the account back, use Scan ~ or Add folder."))
            }
        }
    }
}
