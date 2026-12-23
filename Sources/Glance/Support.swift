import CryptoKit
import Foundation
import os

enum Support {
    /// macOS unified log (Console app, or `log show --predicate 'subsystem == "dev.local.glance"'`):
    /// rotated by the system, unlike the old ~/Library/Logs/Glance.log. Never log tokens.
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.local.glance", category: "glance")

    static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    /// Private per-app storage: ~/Library/Application Support/Glance, readable only by the user.
    static func privateFile(_ name: String) -> URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Glance")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent(name)
    }

    static func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func sha256Prefix(_ string: String, length: Int = 8) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined().prefix(length).description
    }

    /// Readable plan name from an API code: "self_serve_business_prolite" → "Business", "pro" → "Pro".
    static func planName(_ raw: String) -> String {
        let words = raw.lowercased().split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " }).map(String.init)
        let known = ["enterprise": "Enterprise", "business": "Business", "team": "Team", "edu": "Edu",
                     "max": "Max", "pro": "Pro", "plus": "Plus", "free": "Free"]
        for key in ["enterprise", "business", "team", "edu", "max", "pro", "plus", "free"] where words.contains(key) {
            return known[key]!
        }
        return words.map(\.capitalized).joined(separator: " ")
    }

    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func decodeJWT(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Newest `*.jsonl` under `dir`, by modification date.
    static func newestJSONL(in dir: URL) -> URL? {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        var best: (URL, Date)?
        for case let url as URL in e where url.pathExtension == "jsonl" {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if best == nil || date > best!.1 { best = (url, date) }
        }
        return best?.0
    }

    /// Last lines of a file, newest first, parsed as JSON objects.
    static func tailJSONLines(of url: URL, maxBytes: Int = 1_000_000) -> [[String: Any]] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        return lines.reversed().compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    static func parseISODate(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    static func httpGET(_ url: URL, headers: [String: String]) async throws -> [String: Any] {
        try await http(url, method: "GET", headers: headers, body: nil)
    }

    static func httpPOSTJSON(_ url: URL, body: [String: Any]) async throws -> [String: Any] {
        try await http(url, method: "POST",
                       headers: ["Content-Type": "application/json", "Accept": "application/json"],
                       body: try JSONSerialization.data(withJSONObject: body))
    }

    private static func http(_ url: URL, method: String, headers: [String: String], body: Data?) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw FetchError.http(status) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw FetchError.badResponse }
        return json
    }
}

/// HTTP failures; turned into an `AccountProblem` for the UI.
enum FetchError: Error {
    case http(Int)
    case badResponse
    /// Valid JSON but without the fields Glance reads: the API changed. Carries the keys it had.
    case unknownFormat(keys: [String])
}
