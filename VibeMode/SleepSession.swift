import Foundation

/// Only the privileged helper can create the persistent marker. It does so
/// before changing a confirmed 0 and removes it only after verifying 0.
struct SleepSession {
    let read: () -> Bool?
    let marked: () -> Bool
    let write: (Bool) throws -> Void
    private(set) var expectsRestore = false

    init(read: @escaping () -> Bool? = PowerSnapshot.sleepDisabledFlag,
         marked: @escaping () -> Bool = Privilege.hasSession,
         write: @escaping (Bool) throws -> Void = Privilege.setSleepDisabled) {
        self.read = read
        self.marked = marked
        self.write = write
    }

    enum Failure: LocalizedError {
        case unknown, pending, activation, restoration
        var errorDescription: String? {
            switch self {
            case .unknown: return "Could not read the sleep setting. Check Power and try again."
            case .pending: return "Restore the previous session before starting Vibe."
            case .activation: return "Could not verify closed-lid mode."
            case .restoration: return "Sleep restoration was not confirmed. Retry or check Power."
            }
        }
    }

    enum Mode: String {
        case external = "Sleep was already disabled outside this session"
        case persistent = "SleepDisabled verified"
        case temporary = "Temporary lid override only"
    }

    mutating func begin(useHelper: Bool) throws -> Mode {
        guard !expectsRestore, !marked() else { throw Failure.pending }
        guard let disabled = read() else { throw Failure.unknown }
        if disabled { return .external }
        guard useHelper else { return .temporary }
        try write(true)
        expectsRestore = true
        guard marked(), read() == true else { throw Failure.activation }
        return .persistent
    }

    /// The caller can safely repeat this after a crash or a failed attempt.
    /// A legacy dirty flag cannot establish ownership on its own.
    mutating func restore(legacyDirty: Bool = false) throws {
        if marked() {
            expectsRestore = true
            try write(false)
        }
        guard expectsRestore || legacyDirty else { return }
        guard !marked(), read() == false else { throw Failure.restoration }
        expectsRestore = false
    }
}

enum PowerSnapshot {
    static func sleepDisabledFlag() -> Bool? {
        let result = ProcessRunner.run("/usr/bin/pmset", ["-g"])
        guard result.exitCode == 0 else { return nil }
        return parseSleepDisabled(result.stdout)
    }

    static func parseSleepDisabled(_ text: String) -> Bool? {
        var hasCurrentSettings = false
        var hasSleep = false
        var flag: Bool?
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            switch fields.first?.lowercased() {
            case "sleepdisabled":
                guard flag == nil, fields.count == 2, ["0", "1"].contains(fields[1]) else { return nil }
                flag = fields[1] == "1"
            case "currently":
                hasCurrentSettings = line.trimmingCharacters(in: .whitespaces) == "Currently in use:"
            case "sleep":
                hasSleep = fields.count >= 2 && Int(fields[1]) != nil
            default: break
            }
        }
        // Some macOS releases omit SleepDisabled at its factory default.
        if flag == nil && hasCurrentSettings && hasSleep { return false }
        return flag
    }
}
