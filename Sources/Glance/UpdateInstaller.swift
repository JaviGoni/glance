import CryptoKit
import Foundation
import Security

/// Downloads, checks and swaps the app. Nothing in the installed app is touched until the new one
/// has passed every check, and the old one is put back if the swap fails.
///
/// The checks prove the zip is the one in the GitHub release, not who uploaded it: Glance is
/// signed ad hoc, so whoever controls the GitHub account controls the updates.
enum UpdateInstaller {
    struct Installed: Sendable {
        /// Temporary folder that holds the previous app until the new one opens.
        let workFolder: URL
        let previousApp: URL
    }

    /// `onProgress` gets the downloaded fraction, and 1 once the zip is here and only installing is left.
    static func install(_ release: UpdateRelease, over app: URL, bundleID: String, currentBuild: Int,
                        onProgress: @escaping @Sendable (Double) -> Void) async throws -> Installed {
        guard canReplace(app) else { throw UpdateError.notReplaceable }
        // Same volume as the app, so the swap is two renames and never a half-copied app.
        guard let folder = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                        appropriateFor: app, create: true) else { throw UpdateError.notReplaceable }
        do {
            let zip = folder.appendingPathComponent("Glance.zip")
            try await download(release, to: zip, onProgress: onProgress)
            onProgress(1)
            let unpacked = folder.appendingPathComponent("new")
            try unzip(zip, to: unpacked)
            let newApp = unpacked.appendingPathComponent("Glance.app")
            try verify(newApp, release: release, bundleID: bundleID, currentBuild: currentBuild)
            let previous = folder.appendingPathComponent("previous.app")
            try swap(app, with: newApp, keeping: previous)
            return Installed(workFolder: folder, previousApp: previous)
        } catch {
            // `previous.app` is only left here if it couldn't be put back: never delete that copy.
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("previous.app").path) {
                try? FileManager.default.removeItem(at: folder)
            }
            throw error
        }
    }

    static func canReplace(_ app: URL) -> Bool {
        app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: app.path)
    }

    static func download(_ release: UpdateRelease, to zip: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            let (file, response) = try await URLSession.shared.download(for: URLRequest(url: release.download, timeoutInterval: 60),
                                                                         delegate: DownloadProgress(expected: release.bytes, onChange: onProgress))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
            try FileManager.default.moveItem(at: file, to: zip)
        } catch {
            Support.log("update: download failed (\((error as NSError).domain) \((error as NSError).code))")
            throw UpdateError.download
        }
        guard matches(zip, release: release) else {
            Support.log("update: checksum mismatch")
            throw UpdateError.damaged
        }
    }

    static func matches(_ zip: URL, release: UpdateRelease) -> Bool {
        guard let data = try? Data(contentsOf: zip, options: .mappedIfSafe), data.count == release.bytes else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == release.sha256
    }

    static func unzip(_ zip: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateError.damaged }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.damaged }
    }

    /// It's Glance, it's the promised build, it's newer, this Mac can run it and no file was altered.
    static func verify(_ app: URL, release: UpdateRelease, bundleID: String, currentBuild: Int,
                       system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) throws {
        let isLink = (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? true
        guard !isLink,
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              let build = Int(info["CFBundleVersion"] as? String ?? ""), build == release.build, build > currentBuild
        else {
            Support.log("update: the zip doesn't hold Glance build \(release.build)")
            throw UpdateError.damaged
        }
        let minimum = (info["LSMinimumSystemVersion"] as? String ?? "").split(separator: ".").compactMap { Int($0) }
        let current = [system.majorVersion, system.minorVersion, system.patchVersion]
        if current.lexicographicallyPrecedes(minimum) { throw UpdateError.needsNewerMacOS }

        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else {
            Support.log("update: broken signature")
            throw UpdateError.damaged
        }
    }

    static func swap(_ app: URL, with newApp: URL, keeping previous: URL) throws {
        let files = FileManager.default
        do {
            try files.moveItem(at: app, to: previous)
        } catch {
            Support.log("update: couldn't move the current app (\((error as NSError).code))")
            throw UpdateError.replace
        }
        do {
            try files.moveItem(at: newApp, to: app)
        } catch {
            Support.log("update: couldn't place the new app (\((error as NSError).code))")
            try? files.moveItem(at: previous, to: app)
            throw UpdateError.replace
        }
    }

    /// Waits for this process to quit, then opens the new app. For a moment macOS still counts the old
    /// one as running and `open` fails with -600 (procNotFound), hence the retries. If it keeps refusing,
    /// the previous one goes back. Paths travel as arguments, never inside the script.
    static func scheduleRelaunch(of app: URL, installed: Installed, after pid: Int32) throws {
        let script = """
        while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
        opened=0
        for attempt in 1 2 3 4 5 6 7 8; do
            /bin/sleep 1
            if /usr/bin/open "$2"; then opened=1; break; fi
        done
        if [ $opened = 0 ]; then
            /bin/mv "$2" "$4/failed.app" && /bin/mv "$3" "$2" && /usr/bin/open "$2" || exit 1
        fi
        /bin/rm -rf "$4"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "glance-update", String(pid), app.path, installed.previousApp.path, installed.workFolder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// Reports a download's fraction each time it grows by a whole percent. The async `download` never
/// calls the delegate's own progress method, so this watches the task instead.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let expected: Double
    private let onChange: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?
    private var lastPercent = 0

    init(expected: Int, onChange: @escaping @Sendable (Double) -> Void) {
        self.expected = Double(expected)
        self.onChange = onChange
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let observation = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
            self?.received(task.countOfBytesReceived)
        }
        lock.withLock { self.observation = observation }
    }

    private func received(_ bytes: Int64) {
        let percent = min(Int(Double(bytes) / expected * 100), 99) // 100 is for the caller, once it's checked
        let grew = lock.withLock {
            guard percent > lastPercent else { return false }
            lastPercent = percent
            return true
        }
        if grew { onChange(Double(percent) / 100) }
    }
}
