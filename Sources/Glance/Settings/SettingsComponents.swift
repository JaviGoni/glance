import SwiftUI

/// Optional bold header, then a borderless light-gray card of rows separated by inset dividers.
struct SettingsSection<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 10)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider().padding(.leading, 10) }
                        row
                    }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if let footer {
                Text(LocalizedStringKey(footer))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.bottom, 12)
    }
}

/// Rounded colored square with a white symbol.
struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Icon + title (+ explanation) on the left, a control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    let symbol: String
    let color: Color
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 10) {
            SettingsIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }
}

/// A setting row inside a card: label on the left, control on the right.
struct CardRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            control
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

struct CardDivider: View {
    var body: some View { Divider().padding(.leading, 14) }
}

/// The provider's logo on its brand-colored tile, as used in Settings rows.
struct ProviderTile: View {
    let provider: Provider

    var body: some View {
        ProviderLogo(provider: provider, size: 14)
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(provider.tileColor.gradient,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Small up/down arrows to reorder a row; disabled at the ends.
struct MoveButtons: View {
    let index: Int
    let count: Int
    let onMove: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button { onMove(-1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .help(tr("Subir", "Move up"))
            Button { onMove(1) } label: { Image(systemName: "chevron.down") }
                .disabled(index >= count - 1)
                .help(tr("Bajar", "Move down"))
        }
        .buttonStyle(.borderless)
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(.secondary)
    }
}

/// Small 5 % step slider with its value, shown under a threshold's switch. With a single possible
/// value (orange 10–15 % → red 5 %) only the value shows, since a slider needs a range.
struct ThresholdSlider: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            if range.lowerBound < range.upperBound {
                Slider(value: Binding(get: { Double(value) }, set: { value = Int(($0 / 5).rounded()) * 5 }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 5)
                    .controlSize(.mini)
                    .tint(tint)
                    .frame(width: 110)
            }
            Text("\(value) %")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .frame(width: 36, alignment: .trailing)
        }
    }
}
