import Charts
import SwiftUI

/// Ajustes → Estadísticas: optional cards, each with its own switch in its header; a switched-off
/// card collapses to just that header.
struct StatsPane: View {
    @Environment(UsageStore.self) private var store
    @State private var today: [ModelTokens] = []
    @State private var week: [ModelTokens] = []
    @State private var sessions: [ActiveSession] = []
    @State private var lastSessions: [Provider: ActiveSession] = [:]
    @State private var loading = false

    private var settings: AppSettings { AppSettings.shared }

    /// Accounts shown in the panel (enabled, provider not hidden).
    private var accounts: [AccountConfig] {
        settings.providerOrder.flatMap { store.accounts(for: $0) }
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StatsCard(module: .history, title: tr("Historial de uso", "Usage history"), symbol: "chart.bar.xaxis", color: .blue,
                      footer: tr("Lo que gastaste cada día, en % del límite semanal. Las barras más claras son estimadas a partir de los registros.",
                                 "What you used each day, in % of the weekly limit. Lighter bars are estimated from logs."),
                      accessory: { historyPicker }) {
                ForEach(accounts) { account in
                    HistoryChart(account: account, name: store.displayName(account),
                                 days: store.weekHistory.lastDays(settings.historyDays, accountID: account.id))
                }
            }

            StatsCard(module: .weekComparison, title: tr("Comparativa con la semana pasada", "Comparison with last week"),
                      symbol: "arrow.left.arrow.right", color: .indigo,
                      footer: tr("Últimos 7 días frente a los 7 anteriores.", "Last 7 days against the 7 before.")) {
                ForEach(accounts) { account in
                    let c = store.weekHistory.weekComparison(accountID: account.id)
                    AccountValueRow(account: account, name: store.displayName(account),
                                    detail: tr("Esta semana \(Int(c.current.rounded())) % · anterior \(Int(c.previous.rounded())) %",
                                               "This week \(Int(c.current.rounded())) % · previous \(Int(c.previous.rounded())) %")
                                        + (c.estimated ? tr(" · estimado", " · estimated") : ""),
                                    value: comparisonText(c.current, c.previous))
                }
            }

            StatsCard(module: .breakdown, title: tr("Desglose de Claude", "Claude breakdown"), symbol: "chart.pie", color: Theme.claudeOrange,
                      footer: tr("De dónde viene tu uso semanal, según claude.ai. Codex no ofrece este desglose.",
                                 "Where your weekly usage comes from, per claude.ai. Codex doesn't offer this breakdown.")) {
                breakdown
            }

            StatsCard(module: .cost, title: tr("Tokens y coste estimado", "Tokens and estimated cost"), symbol: "dollarsign.circle", color: .green,
                      footer: tr("Coste a precio de la API de Anthropic, no lo que pagas con tu suscripción. Codex muestra solo tokens: no hay precios fiables de sus modelos.",
                                 "Cost at Anthropic API prices, not what you pay with your subscription. Codex shows tokens only: there are no reliable prices for its models.")
                          + (PriceFeed.shared.updatedText.map { tr(" Precios del \($0).", " Prices from \($0).") } ?? "")) {
                cost
            }

            StatsCard(module: .extraCredits, title: tr("Créditos extra", "Extra credits"), symbol: "creditcard", color: .pink,
                      footer: tr("Claude: uso de pago por encima del plan este mes. Codex: créditos de tu cuenta o el límite por persona de tu equipo.",
                                 "Claude: paid usage beyond your plan this month. Codex: your account's credits or your team's per-person limit.")) {
                ForEach(accounts) { account in
                    let credits = store.snapshots[account.id]?.extraCredits
                    AccountValueRow(account: account, name: store.displayName(account),
                                    detail: creditsDetail(credits), value: creditsText(credits),
                                    progress: credits.flatMap { c in c.enabled ? c.limit.map { (c.used, $0) } : nil })
                }
            }

            StatsCard(module: .sessions, title: tr("Sesiones activas", "Active sessions"), symbol: "terminal", color: .gray,
                      footer: tr("Sesiones de Claude Code y Codex con actividad en los últimos 15 minutos; si no hay, la última de cada uno.",
                                 "Claude Code and Codex sessions with activity in the last 15 minutes; if none, each one's last session.")) {
                activeSessions
            }
        }
        .task(id: PriceFeed.shared.table) { await load() } // again if new prices arrive
    }

    // MARK: Card contents

    private var historyPicker: some View {
        @Bindable var settings = AppSettings.shared
        return Picker("", selection: $settings.historyDays) {
            Text(tr("7 días", "7 days")).tag(7)
            Text(tr("30 días", "30 days")).tag(30)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
    }

    private func comparisonText(_ current: Double, _ previous: Double) -> String {
        guard previous >= 0.5 else { return tr("Sin datos previos", "No earlier data") }
        let change = (current - previous) / previous * 100
        if abs(change) < 3 { return tr("Igual", "Same") }
        let amount = Int(abs(change).rounded())
        return change > 0 ? tr("Un \(amount) % más", "\(amount) % more") : tr("Un \(amount) % menos", "\(amount) % less")
    }

    @ViewBuilder
    private var breakdown: some View {
        let claude = accounts.filter { $0.provider == .claude }
        if claude.isEmpty {
            EmptyText(tr("No hay cuentas de Claude visibles.", "No visible Claude accounts."))
        }
        ForEach(claude) { account in
            let rows = store.snapshots[account.id]?.breakdown ?? []
            VStack(alignment: .leading, spacing: 10) {
                if claude.count > 1 { Text(store.displayName(account)).font(.system(size: 13, weight: .medium)) }
                if rows.isEmpty { EmptyText(tr("Sin datos todavía.", "No data yet.")) }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 12) {
                        Text(row.name).font(.system(size: 13)).frame(width: 110, alignment: .leading)
                        ProgressView(value: min(row.percent, 100), total: 100).tint(Theme.claudeOrange)
                        Text("\(Int(row.percent.rounded())) %").font(.system(size: 13).monospacedDigit())
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var cost: some View {
        if loading && week.isEmpty {
            EmptyText(tr("Leyendo registros…", "Reading logs…"))
        } else if week.isEmpty {
            EmptyText(tr("Sin uso en los últimos 7 días.", "No usage in the last 7 days."))
        } else {
            HStack(spacing: 12) {
                TokenTotal(title: tr("Hoy", "Today"), models: today)
                TokenTotal(title: tr("Últimos 7 días", "Last 7 days"), models: week)
            }
            VStack(spacing: 8) {
                ForEach(week, id: \.model) { model in
                    HStack {
                        Text(model.model).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(Self.tokens(model.total)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        Text(model.estimatedCost.map(Self.money) ?? "—").font(.system(size: 12).monospacedDigit())
                            .frame(width: 80, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func creditsText(_ credits: ExtraCredits?) -> String {
        guard let credits else { return tr("Sin datos", "No data") }
        guard credits.enabled else { return tr("Desactivados", "Off") }
        let format: (Double) -> String = { value in
            if let code = credits.currency { return value.formatted(.currency(code: code).locale(L10n.locale)) }
            return value.formatted(.number.precision(.fractionLength(0...2)).locale(L10n.locale))
        }
        let unit = credits.currency == nil ? tr(" créditos", " credits") : ""
        guard let limit = credits.limit else { return format(credits.used) + unit }
        return "\(format(credits.used)) / \(format(limit))" + unit
    }

    private func creditsDetail(_ credits: ExtraCredits?) -> String {
        guard let credits, credits.enabled else { return tr("Sin uso de pago", "No paid usage") }
        if credits.limit != nil { return tr("Gastado de tu límite", "Used of your limit") }
        return credits.currency == nil ? tr("Saldo disponible", "Available balance") : tr("Gastado este mes", "Used this month")
    }

    /// Provider by provider in the user's order (Claude first by default): its active sessions, or
    /// a gray row with its last one when it isn't working.
    @ViewBuilder
    private var activeSessions: some View {
        let providers = settings.providerOrder.filter { !store.accounts(for: $0).isEmpty }
        if sessions.isEmpty, loading {
            EmptyText(tr("Buscando…", "Looking…"))
        }
        ForEach(providers, id: \.self) { provider in
            let active = sessions.filter { $0.provider == provider }
            if active.isEmpty {
                HStack(spacing: 10) {
                    ProviderTile(provider: provider).opacity(0.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("\(provider.title) · sin actividad ahora", "\(provider.title) · no activity now")).font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        if let last = lastSessions[provider] {
                            (Text(tr("Última ", "Last ")) + Text(last.lastActivity, format: .relative(presentation: .named))
                                + Text(tr(" en \(last.project)", " in \(last.project)")))
                                .font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                }
            }
            ForEach(active) { session in
                HStack(spacing: 10) {
                    ProviderTile(provider: session.provider)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.project).font(.system(size: 13))
                        if let model = session.model {
                            Text(model).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(session.lastActivity, format: .relative(presentation: .named))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: Loading

    private func load() async {
        loading = true
        defer { loading = false }
        let claudeDirs = accounts.filter { $0.provider == .claude }.map(\.url)
        let codexDirs = accounts.filter { $0.provider == .codex }.map(\.url)
        let startOfToday = Calendar.current.startOfDay(for: Date())
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
        // The log index runs off the main thread (it's an actor) and only reads what's new.
        let result = (await Stats.tokens(claudeDirs: claudeDirs, codexDirs: codexDirs, since: startOfToday),
                      await Stats.tokens(claudeDirs: claudeDirs, codexDirs: codexDirs, since: weekStart),
                      await Stats.activeSessions(claudeDirs: claudeDirs, codexDirs: codexDirs),
                      await Stats.lastSessions(claudeDirs: claudeDirs, codexDirs: codexDirs))
        // Models grouped by provider in the user's order (Claude first by default), biggest first inside.
        let order = settings.providerOrder
        let rank = { (m: ModelTokens) in order.firstIndex(of: m.model.hasPrefix("claude") ? .claude : .codex) ?? 0 }
        let sorted = { (list: [ModelTokens]) in list.sorted { (rank($0), -$0.total) < (rank($1), -$1.total) } }
        (today, week, sessions, lastSessions) = (sorted(result.0), sorted(result.1), result.2, result.3)
    }

    static func tokens(_ value: Double) -> String {
        "\(value.formatted(.number.notation(.compactName).locale(L10n.locale))) tokens"
    }

    static func money(_ value: Double) -> String {
        "≈ " + value.formatted(.currency(code: "USD").locale(L10n.locale))
    }
}

/// A card with its switch in the header. Off: just the header, dimmed. On: content and footer.
private struct StatsCard<Content: View, Accessory: View>: View {
    let module: StatsModule
    let title: String
    let symbol: String
    let color: Color
    let footer: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(module: StatsModule, title: String, symbol: String, color: Color, footer: String,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.module = module
        self.title = title
        self.symbol = symbol
        self.color = color
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        @Bindable var settings = AppSettings.shared
        let isOn = settings.statsModules.contains(module)
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    SettingsIcon(symbol: symbol, color: isOn ? color : .gray)
                    Text(title).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOn ? .primary : .secondary)
                    Spacer()
                    if isOn { accessory }
                    Toggle("", isOn: Binding(
                        get: { isOn },
                        set: { if $0 { settings.statsModules.insert(module) } else { settings.statsModules.remove(module) } }
                    ))
                    .labelsHidden()
                    .controlSize(.small)
                }
                .padding(12)

                if isOn {
                    Divider().padding(.horizontal, 12)
                    VStack(alignment: .leading, spacing: 16) { content }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if isOn {
                Text(footer).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }
        }
    }
}

/// Logo tile, name and a detail line on the left; a value (and optional bar) on the right.
private struct AccountValueRow: View {
    let account: AccountConfig
    let name: String
    let detail: String
    let value: String
    var progress: (used: Double, total: Double)? = nil

    var body: some View {
        HStack(spacing: 10) {
            ProviderTile(provider: account.provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 13)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                Text(value).font(.system(size: 13, weight: .medium).monospacedDigit())
                if let progress, progress.total > 0 {
                    ProgressView(value: min(progress.used, progress.total), total: progress.total)
                        .tint(.pink).frame(width: 90)
                }
            }
        }
    }
}

/// "Hoy · 1,2 M tokens · ≈ 4,80 US$" as a small tile (cost only counts models with a known price).
private struct TokenTotal: View {
    let title: String
    let models: [ModelTokens]

    var body: some View {
        let total = models.reduce(0) { $0 + $1.total }
        let cost = models.compactMap(\.estimatedCost).reduce(0, +)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(StatsPane.money(cost)).font(.system(size: 17, weight: .semibold).monospacedDigit())
            Text(StatsPane.tokens(total)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct EmptyText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One account's daily bars, without grid lines; estimated days lighter. Nothing used in the period
/// shows a line of text instead of an empty chart.
private struct HistoryChart: View {
    let account: AccountConfig
    let name: String
    let days: [(day: Date, used: Double, estimated: Bool)]

    var body: some View {
        let color = account.provider == .claude ? Theme.claudeOrange : Color.primary.opacity(0.7)
        let total = days.reduce(0) { $0 + $1.used }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProviderTile(provider: account.provider)
                Text(name).font(.system(size: 13)).lineLimit(1)
                Spacer()
                if total >= 0.5 {
                    Text(tr("\(Int(total.rounded())) % en total", "\(Int(total.rounded())) % in total"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if total < 0.5 {
                EmptyText(tr("Sin uso en este periodo.", "No usage in this period."))
                    .padding(.leading, 32)
            } else {
                Chart(Array(days.enumerated()), id: \.offset) { _, entry in
                    BarMark(x: .value(tr("Día", "Day"), entry.day, unit: .day),
                            y: .value("%", entry.used), width: .ratio(0.6))
                        .foregroundStyle(color.opacity(entry.estimated ? 0.45 : 1))
                        .cornerRadius(3)
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: days.count > 7 ? 7 : 1)) { _ in
                        AxisValueLabel(format: days.count > 7 ? .dateTime.day().month(.abbreviated) : .dateTime.weekday(.abbreviated))
                            .font(.system(size: 10))
                    }
                }
                .environment(\.locale, L10n.locale)
                .frame(height: 100)
            }
        }
    }
}
