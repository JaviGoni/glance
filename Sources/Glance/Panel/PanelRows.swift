import SwiftUI

/// A provider's accounts; the first one carries the provider's logo and name.
struct ProviderBlock: View {
    @Environment(UsageStore.self) private var store
    let provider: Provider
    let accounts: [AccountConfig]
    let style: PanelStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                AccountRow(provider: provider, account: account, snapshot: store.snapshots[account.id],
                           showsProvider: index == 0, style: style)
            }
        }
    }
}

/// One account: name, plan and last update; then (unless the panel is compact) email, model, one
/// line per limit with its forecast, the 7-day chart, reset credits and notes; and any problem.
struct AccountRow: View {
    @Environment(UsageStore.self) private var store
    let provider: Provider
    let account: AccountConfig
    let snapshot: AccountSnapshot?
    let showsProvider: Bool
    let style: PanelStyle

    var body: some View {
        let compact = AppSettings.shared.compactPanel
        VStack(alignment: .leading, spacing: style.rowSpacing) {
            if showsProvider {
                HStack(spacing: style.logoSpacing) {
                    ProviderLogo(provider: provider, size: style.logoSize)
                    Text(provider.title).font(.system(size: style.providerSize, weight: .semibold))
                }
                .foregroundStyle(provider.tint)
            }
            VStack(alignment: .leading, spacing: style.rowSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    AccountNameLink(provider: provider, name: store.displayName(account), size: style.nameSize)
                    if let plan = snapshot?.plan {
                        Text(plan).font(.system(size: style.detailSize)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let updated = snapshot?.updatedAt {
                        Text(updated, format: .relative(presentation: .named))
                            .font(.system(size: style.detailSize)).foregroundStyle(.tertiary)
                    }
                }
                if !compact, !account.alias.isEmpty, let email = snapshot?.email {
                    Text(email).font(.system(size: style.detailSize)).foregroundStyle(.secondary)
                }
                if !compact, let model = snapshot?.model {
                    Label(model, systemImage: "cpu").font(.system(size: style.detailSize)).foregroundStyle(.secondary)
                }
                if snapshot == nil {
                    Text(tr("cargando…", "loading…")).font(.system(size: style.detailSize)).foregroundStyle(.tertiary)
                }
                ForEach(snapshot?.windows ?? [], id: \.label) { window in
                    WindowRow(window: window, style: style)
                    if !compact {
                        PaceLine(pace: store.pace(for: account, window: window), window: window, fontSize: style.detailSize)
                            .padding(.leading, style.labelWidth + style.barSpacing)
                    }
                }
                if !compact, AppSettings.shared.showWeekHistory, snapshot?.windows.contains(where: { $0.label == UsageWindow.weekLabel }) == true {
                    WeekChart(days: store.weekHistory.lastSevenDays(accountID: account.id),
                              labelWidth: style.labelWidth, labelSize: style.labelSize)
                }
                if !compact, let credits = snapshot?.resetCredits {
                    Label(resetText(credits, usable: snapshot?.usableResetCredits), systemImage: "arrow.clockwise")
                        .font(.system(size: style.detailSize)).foregroundStyle(.secondary)
                }
                if !compact, let note = snapshot?.note {
                    Text(note).font(.system(size: style.detailSize - 1)).foregroundStyle(.tertiary)
                }
                if let problem = snapshot?.problem {
                    let retry = snapshot?.retryAt.map { tr("; reintento a las \(UsageWindow.formatReset($0))", "; retrying at \(UsageWindow.formatReset($0))") } ?? ""
                    Label { Text(inlineMarkdown(problem.message(for: provider) + retry)) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .font(.system(size: style.detailSize)).foregroundStyle(.orange)
                }
            }
            .padding(.leading, style.indent)
        }
    }

    private func resetText(_ credits: Int, usable: Int?) -> String {
        let base = credits == 1 ? tr("1 reinicio de límites disponible", "1 limit reset available")
            : tr("\(credits) reinicios de límites disponibles", "\(credits) limit resets available")
        guard let usable, usable > 0 else { return base }
        return base + tr(" · \(usable) usable\(usable == 1 ? "" : "s") ahora", " · \(usable) usable now")
    }
}

/// One limit on a single line: label · bar · % left · reset.
struct WindowRow: View {
    let window: UsageWindow
    let style: PanelStyle

    var body: some View {
        let level = UsageWindow.level(window.usedPercent)
        HStack(spacing: style.barSpacing) {
            Text(window.label).font(.system(size: style.labelSize)).foregroundStyle(.secondary)
                .frame(width: style.labelWidth, alignment: .leading)
            if style.isGlass {
                GlassBar(fraction: window.remainingPercent / 100, color: level == .normal ? Color.primary.opacity(0.85) : level.color)
            } else {
                ProgressView(value: window.remainingPercent, total: 100).tint(level.color)
            }
            Text("\(Int(window.remainingPercent.rounded()))%")
                .font(.system(size: style.percentSize, weight: .semibold).monospacedDigit())
                .foregroundStyle(level == .normal ? Color.primary : level.color)
                .lineLimit(1)
                .fixedSize()
                .frame(width: style.percentWidth, alignment: .trailing)
            TimelineView(.everyMinute) { _ in // keeps the countdown current between refreshes
                Text(window.resetText)
                    .font(.system(size: style.resetSize).monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
            }
            .frame(minWidth: style.resetWidth, alignment: .trailing)
        }
    }
}

/// Thin capsule gauge for the glass panel: faint track, solid fill with a soft glow.
private struct GlassBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12))
                Capsule()
                    .fill(color)
                    .frame(width: max(geo.size.width * fraction, fraction > 0 ? 5 : 0))
                    .shadow(color: color.opacity(0.4), radius: 2)
            }
        }
        .frame(height: 5)
        .animation(.smooth, value: fraction)
    }
}

/// Small chart of the last 7 days: one bar per day (today last, in the accent color), scaled to the
/// busiest day. Days without use still get a stub, so all 7 always show.
private struct WeekChart: View {
    let days: [(day: Date, used: Double, estimated: Bool)]
    let labelWidth: CGFloat
    let labelSize: CGFloat

    private static let barHeight: CGFloat = 18

    var body: some View {
        let peak = max(days.map(\.used).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 10) {
            Text(tr("7 días", "7 days")).font(.system(size: labelSize)).foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, entry in
                    let isToday = index == days.count - 1
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(isToday ? Color.accentColor : Color.primary.opacity(entry.used > 0 ? 0.45 : 0.15))
                            .frame(width: 12, height: max(2, Self.barHeight * entry.used / peak))
                            .frame(height: Self.barHeight, alignment: .bottom)
                        Text(Self.letter(entry.day))
                            .font(.system(size: 9, weight: isToday ? .semibold : .regular))
                            .foregroundStyle(isToday ? .primary : .secondary)
                    }
                    .help("\(Self.dayName(entry.day)): \(Int(entry.used.rounded())) %"
                          + (entry.estimated ? tr(" (estimado)", " (estimated)") : ""))
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "L M X J V S D" / "M T W T F S S".
    private static func letter(_ day: Date) -> String {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        return calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1]
    }

    private static func dayName(_ day: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = "EEEE d"
        return f.string(from: day)
    }
}

/// "A este ritmo se agota hacia las 14:10" under a window's bar. Running out before the reset is
/// shown for every window; "llegas al reinicio" only for the 5-hour one, to keep the panel quiet.
private struct PaceLine: View {
    let pace: Pace?
    let window: UsageWindow
    let fontSize: CGFloat

    var body: some View {
        switch pace {
        case let .runsOut(date):
            Label(runsOutText(date), systemImage: "timer")
                .font(.system(size: fontSize)).foregroundStyle(.orange)
        case .lasts where window.label == UsageWindow.fiveHourLabel:
            Label(tr("A este ritmo llegas al reinicio", "At this pace it lasts until the reset"), systemImage: "timer")
                .font(.system(size: fontSize)).foregroundStyle(.tertiary)
        default:
            EmptyView()
        }
    }

    private func runsOutText(_ date: Date) -> String {
        let time = UsageWindow.formatReset(date)
        let today = Calendar.current.isDateInToday(date)
        return tr("A este ritmo se agota hacia \(today ? "las" : "el") \(time)", "At this pace it runs out around \(time)")
    }
}

/// Account name that opens the provider's usage page (claude.ai / ChatGPT) when clicked.
private struct AccountNameLink: View {
    let provider: Provider
    let name: String
    let size: CGFloat
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(provider.usageURL)
        } label: {
            Text(name)
                .font(.system(size: size, weight: .medium))
                .underline(hovering)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .onHover { hovering = $0 }
        .help(tr("Abrir la página de uso de \(provider.title)", "Open \(provider.title)'s usage page"))
    }
}

private extension UsageLevel {
    var color: Color {
        switch self {
        case .normal: .accentColor
        case .warning: .orange
        case .critical: .red
        }
    }
}

/// Renders `code` and other inline Markdown in messages such as "ejecuta `claude`".
private func inlineMarkdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}
