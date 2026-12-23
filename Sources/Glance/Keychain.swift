import Foundation

/// Generic passwords through `/usr/bin/security`, the tool Claude Code itself uses. The CLI's items
/// already trust it, so Glance reads and updates them without a prompt; calling the Security
/// framework directly would make macOS ask again after every Glance update, because an ad-hoc
/// signed app gets a new identity with each build.
enum Keychain {
    enum KeychainError: Error, CustomStringConvertible {
        /// The item may exist, but `security` failed or never answered (locked keychain, a permission
        /// dialog nobody clicked): its exit code and what it printed on stderr.
        case failed(status: Int32, message: String)
        /// Longer than `security` accepts from stdin; nothing was written.
        case tooLong
        /// It said it worked, but reading the item back gives something else.
        case notStored

        var description: String {
            switch self {
            case let .failed(status, message): "security exited \(status): \(message)"
            case .tooLong: "the secret is too long for security, left as it was"
            case .notStored: "the item read back doesn't match what was written"
            }
        }
    }

    /// `security` exits with this when there's no such item.
    private static let notFound: Int32 = 44
    /// `security -i` reads lines into a 4096-byte buffer. What doesn't fit is cut and *still saved*,
    /// which would ruin Claude Code's session, so anything close to it isn't sent.
    static let longestCommand = 4000
    /// Longest wait for `security`. Without it, an unanswered dialog would stop every later refresh.
    private static let timeout: TimeInterval = 30

    /// The item's secret, or nil when there's no such item. Throws when it can't be told.
    static func read(service: String) async throws -> String? {
        let result = await run(["find-generic-password", "-s", service, "-w"])
        if result.status == notFound { return nil }
        guard result.status == 0 else { throw KeychainError.failed(status: result.status, message: result.error) }
        return result.output.isEmpty ? nil : result.output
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

    /// The line for `security -i` that saves the item, or nil if it's too long to send safely.
    static func writeCommand(service: String, account: String, password: String) -> String? {
        guard !password.contains(where: \.isNewline) else { return nil }
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let command = "add-generic-password -U -a \(quoted(account)) -s \(quoted(service)) -w \(quoted(password))"
        return command.utf8.count <= longestCommand ? command : nil
    }

    /// Updates (or creates) the item and checks it by reading it back; if that fails, puts `previous`
    /// back. The secret goes through stdin, never on the command line where other processes could see it.
    static func write(service: String, account: String, password: String, previous: String?) async throws {
        guard let command = writeCommand(service: service, account: account, password: password) else { throw KeychainError.tooLong }
        let result = await run(["-i"], stdin: command + "\n")
        do {
            // In interactive mode a failing command prints to stderr even when the exit code is 0.
            guard result.status == 0, result.error.isEmpty else {
                // Not `result.error`: it can quote part of the line, secret included.
                throw KeychainError.failed(status: result.status, message: "couldn't save the item")
            }
            guard try await read(service: service) == password else { throw KeychainError.notStored }
        } catch {
            if let previous, let undo = writeCommand(service: service, account: account, password: previous) {
                _ = await run(["-i"], stdin: undo + "\n")
            }
            throw error
        }
    }

    struct Output: Sendable {
        var status: Int32
        var output: String
        var error: String
    }

    /// Runs a tool and collects what it prints; past `timeout` it's stopped and gives a failure.
    static func run(_ arguments: [String], stdin: String? = nil, tool: String = "/usr/bin/security",
                    timeout: TimeInterval = timeout) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                let out = Pipe(), err = Pipe(), input = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = input
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: Output(status: -1, output: "", error: error.localizedDescription))
                    return
                }
                let pid = process.processIdentifier
                let stop = DispatchWorkItem { kill(pid, SIGTERM) }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: stop)
                if let stdin { try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8)) }
                try? input.fileHandleForWriting.close()
                // Read before waiting: a tool that fills the pipe wouldn't exit until somebody reads it.
                let text = { (pipe: Pipe) in
                    String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let output = text(out), error = text(err)
                process.waitUntilExit()
                stop.cancel()
                let timedOut = process.terminationReason == .uncaughtSignal
                continuation.resume(returning: Output(status: timedOut ? -1 : process.terminationStatus, output: output,
                                                      error: timedOut ? "stopped, no answer" : error))
            }
        }
    }
}
