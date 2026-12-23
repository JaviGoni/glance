import CryptoKit
import Foundation
import Testing
@testable import Glance

@Suite struct UpdateReleaseTests {
    private func json(name: String = "Glance-0.4-35.zip", host: String = "https://github.com/JaviGoni/glance/releases/download/v1/",
                      digest: String? = "sha256:" + String(repeating: "a", count: 64), size: Int = 1000) -> [String: Any] {
        var asset: [String: Any] = ["name": name, "browser_download_url": host + name, "size": size]
        asset["digest"] = digest
        return ["tag_name": "whatever", "assets": [["name": "notes.txt"], asset]]
    }

    @Test func readsVersionFromZipName() throws {
        let release = try #require(UpdateRelease(json: json()))
        #expect(release.version == "0.4" && release.build == 35 && release.bytes == 1000)
        #expect(release.title(currentVersion: "0.3") == "Glance 0.4")
        #expect(release.title(currentVersion: "0.4") == "Glance 0.4 (35)")
    }

    @Test func rejectsAnythingUnexpected() {
        #expect(UpdateRelease(json: json(name: "Glance.zip")) == nil)
        #expect(UpdateRelease(json: json(host: "https://example.com/JaviGoni/glance/")) == nil)
        #expect(UpdateRelease(json: json(host: "http://github.com/JaviGoni/glance/releases/download/v1/")) == nil)
        #expect(UpdateRelease(json: json(digest: nil)) == nil)
        #expect(UpdateRelease(json: json(digest: "sha256:abc")) == nil)
        #expect(UpdateRelease(json: json(size: 0)) == nil)
        #expect(UpdateRelease(json: json(size: UpdateRelease.maxBytes + 1)) == nil)
        #expect(UpdateRelease(json: [:]) == nil)
    }
}

@Suite struct UpdateInstallerTests {
    private let folder: URL
    private static let id = "dev.local.glance.fake"

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("glance-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0)
    }

    /// A tiny signed app: a copy of /usr/bin/true with Glance's Info.plist fields.
    private func makeApp(_ name: String, build: Int, id: String = id, minimum: String = "15.0") throws -> URL {
        let app = folder.appendingPathComponent(name)
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("Glance"))
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Glance", "CFBundleVersion": String(build),
                    "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": minimum]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    private func release(build: Int, bytes: Int = 1, sha: String = String(repeating: "0", count: 64)) throws -> UpdateRelease {
        let name = "Glance-0.4-\(build).zip"
        return try #require(UpdateRelease(json: ["assets": [["name": name, "size": bytes, "digest": "sha256:\(sha)",
            "browser_download_url": "https://github.com/JaviGoni/glance/releases/download/v/\(name)"]]]))
    }

    private func verify(_ app: URL, promised: Int = 35, current: Int = 34) throws {
        try UpdateInstaller.verify(app, release: release(build: promised), bundleID: Self.id, currentBuild: current)
    }

    @Test func acceptsNewerGlance() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try verify(makeApp("a.app", build: 35))
    }

    @Test func rejectsWrongApps() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: UpdateError.damaged) { try verify(makeApp("other.app", build: 35, id: "com.example.other")) }
        #expect(throws: UpdateError.damaged) { try verify(makeApp("build.app", build: 36)) }
        #expect(throws: UpdateError.damaged) { try verify(makeApp("old.app", build: 33), promised: 33) }
        #expect(throws: UpdateError.needsNewerMacOS) { try verify(makeApp("os.app", build: 35, minimum: "99.0")) }
        #expect(throws: UpdateError.damaged) { try verify(folder.appendingPathComponent("missing.app")) }
    }

    @Test func rejectsAlteredApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try makeApp("a.app", build: 35)
        try Data("x".utf8).write(to: app.appendingPathComponent("Contents/extra"))
        #expect(throws: UpdateError.damaged) { try verify(app) }
    }

    @Test func checksumMustMatch() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("f.zip")
        let data = Data("hello".utf8)
        try data.write(to: file)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(UpdateInstaller.matches(file, release: try release(build: 35, bytes: 5, sha: sha)))
        #expect(!UpdateInstaller.matches(file, release: try release(build: 35, bytes: 6, sha: sha)))
        #expect(!UpdateInstaller.matches(file, release: try release(build: 35, bytes: 5)))
    }

    @Test func failedSwapRestoresThePreviousApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try makeApp("a.app", build: 34)
        let previous = folder.appendingPathComponent("previous.app")
        #expect(throws: UpdateError.replace) {
            try UpdateInstaller.swap(app, with: folder.appendingPathComponent("missing.app"), keeping: previous)
        }
        #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Info.plist").path))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
    }

    @Test func translocatedAppCantBeReplaced() {
        #expect(!UpdateInstaller.canReplace(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/Glance.app")))
    }
}
