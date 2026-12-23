import SwiftUI

/// Colors used in more than one place.
enum Theme {
    /// Claude's clay orange: its logo, tiles and charts.
    static let claudeOrange = Color(red: 0.85, green: 0.47, blue: 0.34)
}

extension Provider {
    /// Logo and text tint on Glance's surfaces: Claude orange, Codex the text color.
    var tint: Color { self == .claude ? Theme.claudeOrange : .primary }
    /// Background of the provider's logo tile in Settings and the welcome screen.
    var tileColor: Color { self == .claude ? Theme.claudeOrange : .black }
}

/// Every UserDefaults key Glance uses, in one place.
enum DefaultsKey {
    // Settings (AppSettings)
    static let alertRemaining = "alertRemaining"
    static let animateWhenWorking = "animateWhenWorking"
    static let coloredMenuBar = "coloredMenuBar"
    static let compactPanel = "compactPanel"
    static let connectionAlerts = "connectionAlerts"
    static let dailySummary = "dailySummary"
    static let dailySummaryHour = "dailySummaryHour"
    static let hiddenProviders = "hiddenProviders"
    static let historyDays = "historyDays"
    static let lowAlerts = "lowAlerts"
    static let menuBarMode = "menuBarMode"
    static let paceAlerts = "paceAlerts"
    static let providerOrder = "providerOrder"
    static let redAlerts = "redAlerts"
    static let redRemaining = "redRemaining"
    static let resetAlerts = "resetAlerts"
    static let resetDisplay = "resetDisplay"
    static let shortcut = "shortcut"
    static let showWeekHistory = "showWeekHistory"
    static let statsModules = "statsModules"
    static let statsModulesVersion = "statsModulesVersion"
    static let updateAlerts = "updateAlerts"
    static let useLiquidGlass = "useLiquidGlass"

    // App state
    static let accounts = "accounts.v1"
    static let brokenAccounts = "brokenAccounts.v1"
    static let dailySummaryDate = "dailySummaryDate"
    static let lastSeenVersion = "lastSeenVersion"
    static let notified = "notified.v1"
    static let paceSent = "paceSent.v1"
    static let removedFolders = "removedFolders.v1"
    static let sessionEndSent = "sessionEndSent.v1"
    static let updateNotified = "updateNotified.v1"
    static let welcomeShown = "welcomeShown"
}
