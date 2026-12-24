import AppKit
import Observation
import ServiceManagement
import SwiftUI

@main
enum Entry {
    @MainActor private static var delegate: AppDelegate?

    static func main() {
        #if DEBUG
        // Debug builds only (`swift run Glance --dump`): the app colleagues get doesn't include it.
        if CommandLine.arguments.contains("--dump") {
            DebugDump.run()
            return
        }
        // `--update` with GLANCE_UPDATE_FEED: checks, installs and relaunches without any clicks.
        if CommandLine.arguments.contains("--update") {
            Task { @MainActor in
                await Updater.shared.check()
                await Updater.shared.install()
                Support.log("update: --update ended without installing (\(Updater.shared.phase))")
                exit(1)
            }
            NSApplication.shared.run()
            return
        }
        #endif
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let appDelegate = AppDelegate()
            delegate = appDelegate // NSApplication holds its delegate weakly
            app.delegate = appDelegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}

/// Owns the status item, the panel and the accounts window. A hand-made panel instead of
/// `MenuBarExtra` because the latter always draws an opaque material that hides Liquid Glass.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let notifier = Notifier()
    private lazy var store = UsageStore(notifier: notifier)
    private lazy var systemEvents = SystemEvents(store: store)
    private let settings = AppSettings.shared
    private let hotKey = GlobalHotKey()
    private var statusItem: NSStatusItem!
    private var panel: GlancePanel!
    private var accountsWindow: NSWindow?

    /// Providers currently generating, and the spin animation of their logos.
    private lazy var workMonitor = WorkMonitor { [weak self] in
        guard let self else { return [] }
        return self.settings.providerOrder.flatMap { self.store.accounts(for: $0) }.map { ($0.provider, $0.url) }
    }
    private var spinTimer: Timer?
    /// "Claude: te queda un 73 % de las 5 horas…" when hovering the status item.
    private var tooltip: MenuBarTooltip?
    private var spinAngle: Double = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)

        let root = MenuView(onOpenAccounts: { [weak self] in self?.openAccounts() },
                            onQuit: { NSApp.terminate(nil) })
            .environment(store)
            .environment(\.locale, L10n.locale)
        panel = GlancePanel(rootView: root)
        observeLabel()
        if let button = statusItem.button {
            tooltip = MenuBarTooltip(button: button, text: { [weak self] in self?.labelDescription() ?? "" },
                                     isBlocked: { [weak self] in self?.panel.isVisible ?? false })
        }

        GlobalHotKey.action = { [weak self] in self?.togglePanel() }
        observeShortcut()

        systemEvents.start()
        // Asking is what makes macOS point "open at login" to this copy of the app. Without it, after
        // moving Glance or opening another copy, the next login would look for it in the old place.
        Task.detached { _ = SMAppService.mainApp.status }
        Updater.shared.onNewVersion = { [weak self] in self?.notifier.notifyUpdate($0) }
        Updater.shared.start()
        workMonitor.onChange = { [weak self] _ in self?.updateSpin() }
        observeScreens()
        observeAnimationSetting()
        observeAccounts()

        NotificationCenter.default.addObserver(forName: Notifier.openPanelRequest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.panel.isVisible else { return }
                self.showPanel()
            }
        }
        // First launch: welcome screen instead of What's New (both would be too much at once).
        let showNews = Changelog.shouldShowOnLaunch()
        if !UserDefaults.standard.bool(forKey: DefaultsKey.welcomeShown) {
            UserDefaults.standard.set(true, forKey: DefaultsKey.welcomeShown)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.showWelcome() }
        } else if showNews {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showWhatsNew() }
        }
    }

    private var welcomeWindow: NSWindow?

    private func showWelcome() {
        panel.dismiss()
        if welcomeWindow == nil {
            let view = WelcomeView { [weak self] in self?.welcomeWindow?.close() }
                .environment(store)
                .environment(\.locale, L10n.locale)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = tr("Bienvenida", "Welcome")
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.center()
            welcomeWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    /// Starts or stops watching the logs when "Animar el logo" is switched.
    private func observeAnimationSetting() {
        withObservationTracking {
            if settings.animateWhenWorking { workMonitor.start() } else { workMonitor.stop() }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAnimationSetting() }
        }
    }

    /// Accounts changed or a provider was shown or hidden: the monitor watches the new set of log
    /// folders, and alerts already scheduled for what's now off are cancelled.
    private func observeAccounts() {
        withObservationTracking {
            _ = store.accounts
            _ = settings.hiddenProviders
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.workMonitor.foldersChanged()
                self?.store.cancelUnwantedResetAlerts()
                self?.observeAccounts()
            }
        }
    }

    /// Runs the spin timer only while some provider is working and there's a screen to see it on.
    /// Four steps a second: AppKit redraws the item for every display each time its image changes,
    /// and twice as many steps took 10 % of a core.
    private func updateSpin() {
        if workMonitor.working.isEmpty || screensAsleep {
            spinTimer?.invalidate()
            spinTimer = nil
            spinAngle = 0
            updateLabel()
        } else if spinTimer == nil {
            spinTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.spinAngle = (self.spinAngle + 30).truncatingRemainder(dividingBy: 360)
                    self.updateLabel()
                }
            }
            spinTimer?.tolerance = 0.05
        }
    }

    private var screensAsleep = false

    private func observeScreens() {
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screensAsleep = asleep
                    self?.updateSpin()
                }
            }
        }
    }

    /// What's New lives in Settings, as its own pane.
    private func showWhatsNew() {
        SettingsNavigation.shared.pane = .whatsNew
        openAccounts()
    }

    private func observeShortcut() {
        withObservationTracking {
            hotKey.register(settings.shortcut)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeShortcut() }
        }
    }

    @objc private func togglePanel() {
        tooltip?.hide()
        if panel.isVisible {
            panel.dismiss()
        } else if Date().timeIntervalSince(panel.lastDismissed) > 0.3 {
            showPanel()
        }
    }

    private func showPanel() {
        guard let button = statusItem.button else { return }
        panel.show(below: button)
        Task { await store.refreshIfStale() }
    }

    private func openAccounts() {
        panel.dismiss()
        if accountsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView().environment(store).environment(\.locale, L10n.locale))
            controller.safeAreaRegions = [] // SwiftUI lays out under the title bar itself
            let window = NSWindow(contentViewController: controller)
            window.title = tr("Ajustes de Glance", "Glance Settings")
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            // An empty unified toolbar gives Xcode's tall title bar; SwiftUI draws the sidebar and the
            // pane title underneath it, lined up with the traffic lights.
            window.toolbar = NSToolbar(identifier: "GlanceSettings")
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("GlanceSettings")
            // Closed, it goes away: what it shows stops updating, and it's read again next time.
            settingsClosed = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.forgetSettingsWindow() } // once it has finished closing
            }
            accountsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        accountsWindow?.makeKeyAndOrderFront(nil)
    }

    private var settingsClosed: NSObjectProtocol?

    private func forgetSettingsWindow() {
        if let settingsClosed { NotificationCenter.default.removeObserver(settingsClosed) }
        settingsClosed = nil
        accountsWindow?.setFrameAutosaveName("") // free for the next one
        accountsWindow = nil
    }

    /// Re-renders the status item whenever the numbers it shows change.
    private func observeLabel() {
        withObservationTracking {
            updateLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLabel() }
        }
    }

    private var appearanceObservation: NSKeyValueObservation?
    private let labelRenderer = MenuBarLabelRenderer()

    private func updateLabel() {
        guard let button = statusItem.button else { return }
        if appearanceObservation == nil {
            // A colored (non-template) label has to follow light/dark menu bars by itself. AppKit also
            // reports this when the image is set, so the image must only be set when it differs:
            // otherwise each redraw triggers the next one, forever.
            appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                Task { @MainActor in self?.updateLabel() }
            }
        }
        let parts = menuBarReadings.map { $0.part(settings.menuBarMode) }
        // VoiceOver reads what each number is; sighted users get the same text from `tooltip`.
        let description = labelDescription()
        if button.accessibilityLabel() != description { button.setAccessibilityLabel(description) }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let spinning = spinTimer == nil ? [] : workMonitor.working
        let label = MenuBarLabel(parts: parts, colored: settings.coloredMenuBar, dark: isDark, spinning: spinning,
                                 angle: spinning.isEmpty ? 0 : spinAngle, scale: NSScreen.main?.backingScaleFactor ?? 2,
                                 hasUpdate: Updater.shared.available != nil)
        guard labelRenderer.needsUpdate(to: label) else { return }
        if let image = labelRenderer.image(for: label) {
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = "Glance"
        }
    }

    private var menuBarReadings: [MenuBarReading] { settings.providerOrder.compactMap(store.menuBarReading) }

    private func labelDescription() -> String {
        MenuBarReading.description(menuBarReadings,
                                   newVersion: Updater.shared.available?.title(currentVersion: appShortVersion))
    }
}
