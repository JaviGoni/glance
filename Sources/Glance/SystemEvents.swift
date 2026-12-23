import AppKit
import Network

/// Refreshes when the numbers are likely stale: the Mac wakes up, or the network comes back.
/// Without it, after sleep the panel showed data from hours ago until the next 5-minute refresh.
@MainActor
final class SystemEvents {
    private let store: UsageStore
    private let monitor = NWPathMonitor()
    private var wasOnline = true
    private var wakeObserver: NSObjectProtocol?

    init(store: UsageStore) {
        self.store = store
    }

    func start() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Give Wi-Fi a few seconds to reconnect before asking the APIs.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                await self?.store.refresh()
            }
        }

        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "glance.network"))
    }

    private func networkChanged(online: Bool) {
        defer { wasOnline = online }
        guard online, !wasOnline else { return }
        Task { await store.retryOfflineAccountsNow() }
    }
}
