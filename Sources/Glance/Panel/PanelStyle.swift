import SwiftUI

/// Sizes and spacing of the panel, so the Liquid Glass and classic layouts share the same rows.
struct PanelStyle {
    let isGlass: Bool
    let width: CGFloat
    let padding: CGFloat
    /// Space above and below the line between providers.
    let dividerPadding: CGFloat
    let headerSize: CGFloat
    let providerSize: CGFloat
    let logoSize: CGFloat
    let logoSpacing: CGFloat
    let nameSize: CGFloat
    let detailSize: CGFloat
    let rowSpacing: CGFloat
    let labelSize: CGFloat
    let labelWidth: CGFloat
    let percentSize: CGFloat
    let percentWidth: CGFloat
    let resetSize: CGFloat
    let resetWidth: CGFloat
    let barSpacing: CGFloat
    let hoverOpacity: Double
    let buttonCornerRadius: CGFloat

    /// macOS 27+: one clear glass sheet, larger numbers.
    static let glass = PanelStyle(isGlass: true, width: 420, padding: 16, dividerPadding: 12, headerSize: 15, providerSize: 15,
                                  logoSize: 17, logoSpacing: 7, nameSize: 13, detailSize: 12, rowSpacing: 8,
                                  labelSize: 13, labelWidth: 70, percentSize: 16, percentWidth: 54, // fits "100%"
                                  resetSize: 12, resetWidth: 84, barSpacing: 10, hoverOpacity: 0.12, buttonCornerRadius: 9)

    /// macOS 26 and older, or Liquid Glass turned off: popover material, smaller type.
    static let classic = PanelStyle(isGlass: false, width: 400, padding: 14, dividerPadding: 10, headerSize: 13, providerSize: 14,
                                    logoSize: 18, logoSpacing: 8, nameSize: 13, detailSize: 11, rowSpacing: 6,
                                    labelSize: 11, labelWidth: 92, percentSize: 11, percentWidth: 42,
                                    resetSize: 10, resetWidth: 70, barSpacing: 8, hoverOpacity: 0.08, buttonCornerRadius: 5)

    /// Left inset of an account's rows: past the provider logo.
    var indent: CGFloat { logoSize + logoSpacing }
}
