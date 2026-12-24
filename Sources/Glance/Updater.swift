import AppKit
import Observation

/// Looks for a newer Glance on GitHub when it opens and once a day, and installs it when asked to.
/// Never installs by itself.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    enum Phase: Equatable {
        case idle, checking
        /// Downloaded fraction, 0–1.
        case downloading(Double)
        case installing
        case failed(String)
    }

    private(set) var available: UpdateRelease?
    private(set) var phase: Phase = .idle
    /// Last time GitHub answered; nil until the first check of this launch.
    private(set) var lastCheck: Date?

    @ObservationIgnored var onNewVersion: ((UpdateRelease) -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let latest: @Sendable () async throws -> UpdateRelease?

    /// `latest` asks for the last published version; tests pass their own.
    init(latest: @escaping @Sendable () async throws -> UpdateRelease? = { try await Updater.published() }) {
        self.latest = latest
    }

    private static let interval: TimeInterval = 86_400

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing: true
        case .idle, .failed: false
        }
    }

    /// Every hour it sees whether a day has passed, instead of sleeping a whole day: timers stop
    /// while the Mac sleeps, and a check without network gets another chance soon.
    func start() {
        guard loop == nil, Changelog.currentBuild > 0 else { return } // `swift run` has no bundle to update
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                guard let self else { return }
                if self.lastCheck.map({ Date().timeIntervalSince($0) >= Self.interval }) ?? true {
                    await self.check(silent: true)
                }
                await PriceFeed.shared.refreshIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// `silent`: the daily check doesn't show an error when there's no network.
    func check(silent: Bool = false) async {
        guard !isBusy else { return }
        phase = .checking
        do {
            let release = try await latest()
            lastCheck = Date()
            available = release.flatMap { $0.build > Changelog.currentBuild ? $0 : nil }
            phase = .idle
            if let available { onNewVersion?(available) }
        } catch {
            Support.log("update: check failed (\(error))")
            phase = silent ? .idle : .failed(tr("No se ha podido consultar GitHub.", "Couldn't reach GitHub."))
        }
    }

    func install() async {
        guard let release = available, !isBusy, let bundleID = Bundle.main.bundleIdentifier else { return }
        phase = .downloading(0)
        let app = Bundle.main.bundleURL
        let build = Changelog.currentBuild
        do {
            let installed = try await Task.detached {
                try await UpdateInstaller.install(release, over: app, bundleID: bundleID, currentBuild: build) { fraction in
                    Task { @MainActor in Updater.shared.downloaded(fraction) }
                }
            }.value
            Support.log("update: build \(release.build) installed, relaunching")
            do {
                try UpdateInstaller.scheduleRelaunch(of: app, installed: installed, after: ProcessInfo.processInfo.processIdentifier)
            } catch {
                available = nil
                phase = .failed(tr("Glance se ha actualizado. Ciérrala y vuelve a abrirla.", "Glance was updated. Quit it and open it again."))
                return
            }
            NSApp.terminate(nil)
        } catch {
            phase = .failed((error as? UpdateError ?? .replace).message)
        }
    }

    /// Reports can arrive out of order, or after a failure: only forward steps of a download count.
    private func downloaded(_ fraction: Double) {
        guard case let .downloading(current) = phase else { return }
        if fraction >= 1 { phase = .installing } else if fraction > current { phase = .downloading(fraction) }
    }

    /// Nil when nothing is published yet or the release has no valid Glance zip.
    private nonisolated static func published() async throws -> UpdateRelease? {
        #if DEBUG
        // Debug builds only: a local server standing in for GitHub, to try a whole update.
        if let feed = ProcessInfo.processInfo.environment["GLANCE_UPDATE_FEED"], let url = URL(string: feed) {
            return UpdateRelease(json: try await Support.httpGET(url, headers: [:]), downloadBase: "http://127.0.0.1")
        }
        #endif
        do {
            return UpdateRelease(json: try await Support.httpGET(UpdateRelease.latestURL, headers: ["Accept": "application/vnd.github+json"]))
        } catch FetchError.http(404) {
            return nil
        }
    }
}
