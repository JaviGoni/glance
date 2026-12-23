import CoreServices
import Foundation

/// Tells which providers are generating right now: Claude Code and Codex append to their session
/// logs while they work. macOS reports those writes through FSEvents, so nothing is polled while
/// idle; a short timer only runs while some provider is active, to notice when it stops.
@MainActor
final class WorkMonitor {
    /// A log written within this many seconds counts as working; covers pauses between tool calls.
    private static let activeWindow: TimeInterval = 12

    var onChange: ((Set<Provider>) -> Void)?
    private(set) var working: Set<Provider> = []

    private let folders: () -> [(Provider, URL)]
    private var roots: [(provider: Provider, path: String)] = []
    private var lastWrite: [Provider: Date] = [:]
    private var stream: FSEventStreamRef?
    private var expiry: Timer?

    /// `folders` returns the visible accounts' config folders; read again by `foldersChanged()`.
    init(folders: @escaping () -> [(Provider, URL)]) {
        self.folders = folders
    }

    func start() {
        guard stream == nil else { return }
        startStream()
    }

    func stop() {
        stopStream()
        expiry?.invalidate()
        expiry = nil
        lastWrite = [:]
        update([])
    }

    /// Accounts or visible providers changed: watch the new set of log folders.
    func foldersChanged() {
        guard stream != nil else { return }
        stopStream()
        startStream()
    }

    private func startStream() {
        roots = folders().map { provider, dir in
            (provider, dir.appendingPathComponent(provider == .claude ? "projects" : "sessions").resolvingSymlinksInPath().path)
        }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !roots.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<WorkMonitor>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            // The stream delivers on the main queue (set below).
            MainActor.assumeIsolated { monitor.logsChanged(changed) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, roots.map(\.path) as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func logsChanged(_ paths: [String]) {
        let now = Date()
        for path in paths where path.hasSuffix(".jsonl") {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if let root = roots.first(where: { resolved.hasPrefix($0.path + "/") }) {
                lastWrite[root.provider] = now
            }
        }
        recompute()
    }

    /// Working = written within `activeWindow`. The expiry timer exists only while something is.
    private func recompute() {
        let now = Date()
        let active = Set(lastWrite.compactMap { now.timeIntervalSince($0.value) < Self.activeWindow ? $0.key : nil })
        update(active)
        if active.isEmpty {
            expiry?.invalidate()
            expiry = nil
        } else if expiry == nil {
            expiry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.recompute() }
            }
        }
    }

    private func update(_ active: Set<Provider>) {
        guard active != working else { return }
        working = active
        onChange?(active)
    }
}
