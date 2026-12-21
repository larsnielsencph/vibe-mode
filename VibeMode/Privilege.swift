import Foundation

enum PrivilegeError: LocalizedError {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return "Administrator access was cancelled."
        case .failed(let message): return message
        }
    }
}

enum Privilege {
    static let sudoersPath = "/etc/sudoers.d/vibemode"
    static let safetynetPlistPath = "/Library/LaunchDaemons/dk.lars.vibemode.safetynet.plist"
    static let helperPath = "/Library/PrivilegedHelperTools/dk.lars.vibemode.power"
    static let markerPath = "/private/var/db/dk.lars.vibemode.active"

    static func hasSession() -> Bool { FileManager.default.fileExists(atPath: markerPath) }
    static func sudoersPresent() -> Bool { FileManager.default.fileExists(atPath: sudoersPath) }
    static func safetynetPresent() -> Bool { FileManager.default.fileExists(atPath: safetynetPlistPath) }
    static var installed: Bool {
        sudoersPresent() && safetynetPresent() && FileManager.default.isExecutableFile(atPath: helperPath)
    }

    /// Never installs persistent permissions or requests interactive authorization.
    static func setSleepDisabled(_ disabled: Bool) throws {
        let result = ProcessRunner.run("/usr/bin/sudo", ["-n", helperPath, disabled ? "1" : "0"])
        guard result.exitCode == 0 else {
            throw PrivilegeError.failed("The power helper failed. Check Settings → Power.")
        }
    }

    static func installPasswordlessHelper() throws {
        guard let url = Bundle.main.url(forResource: "install-passwordless-pmset", withExtension: "sh")
        else { throw PrivilegeError.failed("Power installer missing. Rebuild VibeMode.") }
        let script = try String(contentsOf: url, encoding: .utf8)
        guard ProcessRunner.run("/usr/bin/codesign",
                                ["--verify", "--strict", Bundle.main.bundlePath]).exitCode == 0 else {
            throw PrivilegeError.failed("Application signature check failed. Rebuild before installing the helper.")
        }
        try runAdministrator(script, arguments: [String(getuid())])
        guard installed, ["0", "1"].allSatisfy({ value in
            ProcessRunner.run("/usr/bin/sudo", ["-n", "-l", helperPath, value]).exitCode == 0
        }) else { throw PrivilegeError.failed("Could not verify the power helper for this user.") }
    }

    static func removePasswordlessHelper() throws {
        try runAdministrator("""
        set -eu
        [ ! -e \(markerPath) ] || exit 1
        if /bin/launchctl print system/dk.lars.vibemode.safetynet >/dev/null 2>&1; then
            /bin/launchctl bootout system/dk.lars.vibemode.safetynet
        fi
        /bin/rm -f \(sudoersPath) \(safetynetPlistPath) \(helperPath)
        """)
    }

    private static func runAdministrator(_ script: String, arguments: [String] = []) throws {
        let payload = Data(script.utf8).base64EncodedString()
        let apple = "do shell script \"echo \(payload) | /usr/bin/base64 -D | /bin/sh -s -- \(arguments.joined(separator: " "))\" with administrator privileges"
        let result = ProcessRunner.run("/usr/bin/osascript", ["-e", apple], timeout: 180)
        guard result.exitCode != 0 else { return }
        if result.stderr.contains("-128") { throw PrivilegeError.cancelled }
        throw PrivilegeError.failed(result.stderr.isEmpty ? "Administrator command failed." : result.stderr)
    }
}
