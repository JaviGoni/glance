import Carbon.HIToolbox
import Foundation
import Observation

enum MenuBarMode: String, CaseIterable, Identifiable {
    case both, fiveHour, week

    var id: String { rawValue }
    var title: String {
        switch self {
        case .both: tr("5 horas y semana", "5 hours and week")
        case .fiveHour: tr("Solo 5 horas", "5 hours only")
        case .week: tr("Solo semana", "Week only")
        }
    }
}

/// A few fixed global shortcuts to toggle the panel (no recorder needed, no Accessibility permission).
enum PanelShortcut: String, CaseIterable, Identifiable {
    case none, optionCommandG, controlOptionG, controlOptionCommandL

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: tr("Ninguno", "None")
        case .optionCommandG: "⌥⌘G"
        case .controlOptionG: "⌃⌥G"
        case .controlOptionCommandL: "⌃⌥⌘L"
        }
    }

    /// Carbon key code and modifier mask for `RegisterEventHotKey`.
    var carbon: (keyCode: UInt32, modifiers: UInt32)? {
        switch self {
        case .none: nil
        case .optionCommandG: (UInt32(kVK_ANSI_G), UInt32(optionKey | cmdKey))
        case .controlOptionG: (UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey))
        case .controlOptionCommandL: (UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey | cmdKey))
        }
    }
}

/// How the reset moment of a limit is shown in the panel.
enum ResetDisplay: String, CaseIterable, Identifiable {
    case time, countdown, both

    var id: String { rawValue }
    var title: String {
        switch self {
        case .time: tr("Hora (15:30)", "Time (15:30)")
        case .countdown: tr("Cuenta atrás (en 2 h 10 min)", "Countdown (in 2 h 10 min)")
        case .both: tr("Las dos", "Both")
        }
    }
}

/// Optional cards in Ajustes → Estadísticas.
enum StatsModule: String, CaseIterable, Identifiable {
    case weekComparison, cost, breakdown, sessions, history, extraCredits

    var id: String { rawValue }
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Orange threshold (also the low-usage alert): what's left, from 50 % down to 10 %.
    static let alertChoices = [50, 40, 30, 25, 20, 15, 10]

    /// Red threshold choices for a given orange one: multiples of 5 from 5 % up to half of the
    /// orange rounded down to 5 (25 % → 10 % or 5 %), so red is always below orange.
    static func redChoices(forOrange orange: Int) -> [Int] {
        let top = max(5, (orange / 2) / 5 * 5)
        return Array(stride(from: top, through: 5, by: -5))
    }

    /// Notify when little is left in a window…
    var lowAlerts: Bool { didSet { save() } }
    /// …that is, this much (%) or less.
    var alertRemaining: Int {
        didSet {
            if let top = Self.redChoices(forOrange: alertRemaining).first, redRemaining > top { redRemaining = top }
            save()
        }
    }
    /// Red bar color when this much (%) or less is left; always below `alertRemaining`.
    var redRemaining: Int { didSet { save() } }
    /// Notify when a window reaches the red threshold.
    var redAlerts: Bool { didSet { save() } }
    /// Providers kept configured but hidden from the panel, the menu bar and notifications.
    var hiddenProviders: Set<Provider> { didSet { save() } }
    var resetDisplay: ResetDisplay { didSet { save() } }
    /// Numbers in the menu bar turn orange/red like the panel bars.
    var coloredMenuBar: Bool { didSet { save() } }
    /// Panel without model, pace, chart or extras: just the bars.
    var compactPanel: Bool { didSet { save() } }
    /// Order of providers in the panel and the menu bar.
    var providerOrder: [Provider] { didSet { save() } }
    /// Notify when an account loses its session (expired token, logged out).
    var connectionAlerts: Bool { didSet { save() } }
    /// Morning notification at 9:00 with what's left of the week and yesterday's use.
    /// Hour of the morning summary (8–12), or nil to not receive it.
    var dailySummaryHour: Int? { didSet { save() } }
    static let dailySummaryHours = [8, 9, 10, 11, 12]
    /// Spin the provider's logo in the menu bar while Claude Code or Codex are working.
    var animateWhenWorking: Bool { didSet { save() } }
    /// Days in the Estadísticas history chart: 7 or 30.
    var historyDays: Int { didSet { save() } }
    /// Cards shown in Ajustes → Estadísticas.
    var statsModules: Set<StatsModule> { didSet { save() } }
    /// Small 7-day usage chart under each account in the panel.
    var showWeekHistory: Bool { didSet { save() } }
    /// Notify when a window that ran low resets.
    var resetAlerts: Bool { didSet { save() } }
    /// Notify when, at the current pace, a window runs out before it resets.
    var paceAlerts: Bool { didSet { save() } }
    /// Notify when a new version of Glance is published.
    var updateAlerts: Bool { didSet { save() } }
    var menuBarMode: MenuBarMode { didSet { save() } }
    var shortcut: PanelShortcut { didSet { save() } }
    /// Liquid Glass panel on macOS 27+; off falls back to the classic panel.
    var useLiquidGlass: Bool { didSet { save() } }

    static var liquidGlassAvailable: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    private init() {
        let d = UserDefaults.standard
        lowAlerts = d.object(forKey: DefaultsKey.lowAlerts) as? Bool ?? true
        let orange = d.object(forKey: DefaultsKey.alertRemaining) as? Int ?? 20
        let orangeValue = Self.alertChoices.contains(orange) ? orange : 10 // 5 % is no longer an orange choice
        alertRemaining = orangeValue
        let red = d.object(forKey: DefaultsKey.redRemaining) as? Int ?? 10
        let reds = Self.redChoices(forOrange: orangeValue)
        redRemaining = reds.contains(red) ? red : reds[0]
        showWeekHistory = d.object(forKey: DefaultsKey.showWeekHistory) as? Bool ?? true
        redAlerts = d.object(forKey: DefaultsKey.redAlerts) as? Bool ?? true
        resetDisplay = ResetDisplay(rawValue: d.string(forKey: DefaultsKey.resetDisplay) ?? "") ?? .time
        coloredMenuBar = d.object(forKey: DefaultsKey.coloredMenuBar) as? Bool ?? true
        compactPanel = d.object(forKey: DefaultsKey.compactPanel) as? Bool ?? false
        let order = (d.stringArray(forKey: DefaultsKey.providerOrder) ?? []).compactMap(Provider.init(rawValue:))
        providerOrder = order + Provider.allCases.filter { !order.contains($0) }
        connectionAlerts = d.object(forKey: DefaultsKey.connectionAlerts) as? Bool ?? true
        if let hour = d.object(forKey: DefaultsKey.dailySummaryHour) as? Int {
            dailySummaryHour = hour == 0 ? nil : hour // 0 stores "off"
        } else {
            dailySummaryHour = (d.object(forKey: DefaultsKey.dailySummary) as? Bool ?? true) ? 9 : nil
        }
        animateWhenWorking = d.object(forKey: DefaultsKey.animateWhenWorking) as? Bool ?? true
        var modules = Set((d.stringArray(forKey: DefaultsKey.statsModules) ?? StatsModule.allCases.map(\.rawValue)).compactMap(StatsModule.init(rawValue:)))
        if d.integer(forKey: DefaultsKey.statsModulesVersion) < 2 { modules.formUnion([.history, .extraCredits]) } // cards added in 0.3 start on
        statsModules = modules
        historyDays = d.object(forKey: DefaultsKey.historyDays) as? Int == 30 ? 30 : 7
        hiddenProviders = Set((d.stringArray(forKey: DefaultsKey.hiddenProviders) ?? []).compactMap(Provider.init(rawValue:)))
        resetAlerts = d.object(forKey: DefaultsKey.resetAlerts) as? Bool ?? true
        paceAlerts = d.object(forKey: DefaultsKey.paceAlerts) as? Bool ?? true
        updateAlerts = d.object(forKey: DefaultsKey.updateAlerts) as? Bool ?? true
        menuBarMode = MenuBarMode(rawValue: d.string(forKey: DefaultsKey.menuBarMode) ?? "") ?? .both
        shortcut = PanelShortcut(rawValue: d.string(forKey: DefaultsKey.shortcut) ?? "") ?? .none
        useLiquidGlass = d.object(forKey: DefaultsKey.useLiquidGlass) as? Bool ?? true
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(lowAlerts, forKey: DefaultsKey.lowAlerts)
        d.set(alertRemaining, forKey: DefaultsKey.alertRemaining)
        d.set(redRemaining, forKey: DefaultsKey.redRemaining)
        d.set(showWeekHistory, forKey: DefaultsKey.showWeekHistory)
        d.set(redAlerts, forKey: DefaultsKey.redAlerts)
        d.set(hiddenProviders.map(\.rawValue).sorted(), forKey: DefaultsKey.hiddenProviders)
        d.set(resetDisplay.rawValue, forKey: DefaultsKey.resetDisplay)
        d.set(coloredMenuBar, forKey: DefaultsKey.coloredMenuBar)
        d.set(compactPanel, forKey: DefaultsKey.compactPanel)
        d.set(providerOrder.map(\.rawValue), forKey: DefaultsKey.providerOrder)
        d.set(connectionAlerts, forKey: DefaultsKey.connectionAlerts)
        d.set(dailySummaryHour ?? 0, forKey: DefaultsKey.dailySummaryHour)
        d.set(animateWhenWorking, forKey: DefaultsKey.animateWhenWorking)
        d.set(statsModules.map(\.rawValue).sorted(), forKey: DefaultsKey.statsModules)
        d.set(2, forKey: DefaultsKey.statsModulesVersion)
        d.set(historyDays, forKey: DefaultsKey.historyDays)
        d.set(resetAlerts, forKey: DefaultsKey.resetAlerts)
        d.set(paceAlerts, forKey: DefaultsKey.paceAlerts)
        d.set(updateAlerts, forKey: DefaultsKey.updateAlerts)
        d.set(menuBarMode.rawValue, forKey: DefaultsKey.menuBarMode)
        d.set(shortcut.rawValue, forKey: DefaultsKey.shortcut)
        d.set(useLiquidGlass, forKey: DefaultsKey.useLiquidGlass)
    }
}

/// System-wide hotkey through Carbon, which works for menu bar apps without extra permissions.
@MainActor
final class GlobalHotKey {
    static var action: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register(_ shortcut: PanelShortcut) {
        unregister()
        guard let carbon = shortcut.carbon else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.action?() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x474C_4E43), id: 1) // "GLNC"
        RegisterEventHotKey(carbon.keyCode, carbon.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }
}
