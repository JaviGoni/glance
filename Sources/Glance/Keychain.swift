import Foundation

/// Generic passwords through `/usr/bin/security`, the tool Claude Code itself uses. The CLI's items
/// already trust it, so Glance reads and updates them without a prompt; calling the Security
/// framework directly would make macOS ask again after every Glance update, because an ad-hoc
/// signed app gets a new identity with each build.
enum Keychain {
    enum WriteError: Error, CustomStringConvertible {
        /// `security` failed: its exit code and what it printed on stderr.
        case failed(status: Int32, message: String)
        /// It said it worked, but reading the item back gives something else.
        case notStored

        var description: String {
            switch self {
            case let .failed(status, message): "security exited \(status): \(message)"
            case .notStored: "the item read back doesn't match what was written"
            }
        }
    }

    /// The item's secret, or nil when there's no such item (or it can't be read).
    static func read(service: String) async -> String? {
        let result = await run(["find-generic-password", "-s", service, "-w"])
        return result.status == 0 && !result.output.isEmpty ? result.output : nil
    }

    /// The `acct` attribute of the item, needed to update it in place.
    static func account(service: String) async -> String? {
        let result = await run(["find-generic-password", "-s", service])
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") where line.contains("\"acct\"<blob>=\"") {
            return line.components(separatedBy: "<blob>=\"").last.map { String($0.dropLast()) }
        }
        return nil
    }

    /// Updates (or creates) the item and checks it by reading it back. The secret goes through stdin
    /// as hex, never on the command line where other processes could see it.
    static func write(service: String, account: String, password: String) async throws {
        let hex = Data(password.utf8).map { String(format: "%02x", $0) }.joined()
        let command = "add-generic-password -U -a \"\(account)\" -s \"\(service)\" -X \(hex)\n"
        let result = await run(["-i"], stdin: command)
        // In interactive mode a failing command prints to stderr even when the exit code is 0.
        guard result.status == 0, result.error.isEmpty else {
            throw WriteError.failed(status: result.status, message: result.error)
        }
        guard await read(service: service) == password else { throw WriteError.notStored }
    }

    private struct Result {
        var status: Int32
        var output: String
        var error: String
    }

    private static func run(_ arguments: [String], stdin: String? = nil) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = arguments
            let out = Pipe(), err = Pipe(), input = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = input
            process.terminationHandler = { p in
                let text = { (pipe: Pipe) in
                    String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                continuation.resume(returning: Result(status: p.terminationStatus, output: text(out), error: text(err)))
            }
            do {
                try process.run()
                if let stdin { input.fileHandleForWriting.write(Data(stdin.utf8)) }
                try? input.fileHandleForWriting.close()
            } catch {
                continuation.resume(returning: Result(status: -1, output: "", error: error.localizedDescription))
            }
        }
    }
}
