import Charts
import SwiftUI

/// A card with its switch in the header. Off: just the header, dimmed. On: content and footer.
struct StatsCard<Content: View, Accessory: View>: View {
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
struct AccountValueRow: View {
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
struct TokenTotal: View {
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

struct EmptyText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One account's daily bars, without grid lines; estimated days lighter. Nothing used in the period
/// shows a line of text instead of an empty chart.
struct HistoryChart: View {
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

/// Provider by provider in the user's order (Claude first by default): its active sessions, or
/// a gray row with its last one when it isn't working.
struct SessionList: View {
    let providers: [Provider]
    let active: [ActiveSession]
    let last: [Provider: ActiveSession]
    let loading: Bool

    var body: some View {
        if active.isEmpty, loading {
            EmptyText(tr("Buscando…", "Looking…"))
        }
        ForEach(providers, id: \.self) { provider in
            let sessions = active.filter { $0.provider == provider }
            if sessions.isEmpty {
                HStack(spacing: 10) {
                    ProviderTile(provider: provider).opacity(0.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("\(provider.title) · sin actividad ahora", "\(provider.title) · no activity now")).font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        if let last = last[provider] {
                            (Text(tr("Última ", "Last ")) + Text(last.lastActivity, format: .relative(presentation: .named))
                                + Text(tr(" en \(last.project)", " in \(last.project)")))
                                .font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                }
            }
            ForEach(sessions) { session in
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
}
