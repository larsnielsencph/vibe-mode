import Foundation

/// A user process that is listening on a local TCP port (typical of Vite, Next,
/// Rails, Docker-published ports, language servers, etc.).
struct ListeningProcess: Equatable, Identifiable {
    var id: String { "\(pid)-\(port)-\(command)" }
    let pid: Int32
    let command: String
    let address: String
    let port: String

    var shortLabel: String {
        "\(command):\(port)"
    }
}

enum ListeningPorts {
    static func current() async -> [ListeningProcess]? {
        await Task.detached(priority: .userInitiated) {
            checkedListeners(ProcessRunner.run(
                "/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]
            ))
        }.value
    }

    /// Missing, partial or malformed output must never authorize quitting apps.
    static func checkedListeners(_ result: ProcessResult) -> [ListeningProcess]? {
        guard result.exitCode == 0, result.stderr.isEmpty, result.stdout.hasSuffix("\n") else { return nil }
        let rows = parseLsofFields(result.stdout)
        return rows.isEmpty ? nil : rows
    }

    /// `lsof -F pcn` records: `p<pid>`, `c<command>`, `n<host:port>`.
    static func parseLsofFields(_ output: String) -> [ListeningProcess] {
        var pid: Int32?
        var command: String?
        var results: [ListeningProcess] = []
        var needsAddress = false
        var pendingFile = false
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            guard let flag = line.first else { continue }
            let rest = String(line.dropFirst())
            switch flag {
            case "p":
                guard !needsAddress, let value = Int32(rest), value > 0 else { return [] }
                needsAddress = true
                pid = value
                command = nil
            case "c":
                guard !rest.isEmpty, pid != nil, command == nil else { return [] }
                command = rest
            case "f":
                // macOS may emit the file descriptor even when only p,c,n are requested.
                guard command != nil, !pendingFile, !rest.isEmpty else { return [] }
                pendingFile = true
                needsAddress = true
            case "n":
                guard let pid, let command, rest.contains(":"),
                      let port = rest.split(separator: ":").last, UInt16(port) != nil else { return [] }
                needsAddress = false
                pendingFile = false
                results.append(make(pid: pid, command: command, address: rest))
            default: return []
            }
        }
        return needsAddress ? [] : unique(results)
    }

    private static func make(pid: Int32, command: String, address: String) -> ListeningProcess {
        let port = address.split(separator: ":").last.map(String.init) ?? address
        return ListeningProcess(pid: pid, command: command, address: address, port: port)
    }

    private static func unique(_ items: [ListeningProcess]) -> [ListeningProcess] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}

struct ProcessResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
}

enum ProcessRunner {
    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String], timeout: TimeInterval = 8) -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return ProcessResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Both pipes must drain while the child is running, even if one fills first.
        let stdout = PipeReader(out.fileHandleForReading)
        let stderr = PipeReader(err.fileHandleForReading)
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            return ProcessResult(exitCode: -1, stdout: "", stderr: "Command timed out")
        }
        guard let output = stdout.value(), let errors = stderr.value() else {
            return ProcessResult(exitCode: -1, stdout: "", stderr: "Could not read command output")
        }
        return ProcessResult(exitCode: process.terminationStatus, stdout: output, stderr: errors)
    }

    // One writer. wait() synchronizes the only read with the completed write.
    private final class PipeReader: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var text: String?

        init(_ file: FileHandle) {
            DispatchQueue.global(qos: .userInitiated).async {
                defer { self.done.signal() }
                do {
                    let bytes = try file.readToEnd() ?? Data()
                    self.text = String(data: bytes, encoding: .utf8)
                } catch {
                    self.text = nil
                }
            }
        }

        func value() -> String? {
            done.wait(timeout: .now() + 2) == .success ? text : nil
        }
    }
}
