import Foundation

/// Persisted preferences. Keep this a plain Codable store so a crash cannot
/// leave "mystery" power state without a matching flag we can inspect on launch.
struct SettingsStore: Codable, Equatable {
    var allowlist: [AllowlistItem]
    var batteryThresholdPercent: Int
    var askBeforeQuitting: Bool
    var warnAboutHeat: Bool
    var sudoersInstalled: Bool
    var lastEnabledSleepDisabled: Bool

    /// Legacy 1.0 recovery hint. The 1.1 helper maintains its own marker.
    var vibeSessionDirty: Bool

    /// Missing in older settings.json; treat as on.
    var useTouchID: Bool?
    var allowlistVersion: Int?

    var isTouchIDEnabled: Bool { useTouchID ?? true }

    mutating func migrateAllowlist() {
        guard allowlistVersion == nil else { return }
        allowlist = AllowlistItem.mergingFactoryDefaults(into: allowlist)
        allowlistVersion = 1
    }

    static let `default` = SettingsStore(
        allowlist: AllowlistItem.factoryDefaults,
        batteryThresholdPercent: 15,
        askBeforeQuitting: true,
        warnAboutHeat: true,
        sudoersInstalled: false,
        lastEnabledSleepDisabled: false,
        vibeSessionDirty: false,
        useTouchID: true,
        allowlistVersion: 1
    )

    var clampedBatteryThreshold: Int {
        min(90, max(5, batteryThresholdPercent))
    }
}

enum SettingsDisk {
    private static let filename = "settings.json"

    private static var fileURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = root.appendingPathComponent("VibeMode", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(filename)
    }

    static func load() -> SettingsStore {
        guard let data = try? Data(contentsOf: fileURL) else { return .default }
        guard var decoded = try? JSONDecoder().decode(SettingsStore.self, from: data) else {
            return .default
        }
        decoded.migrateAllowlist()
        return decoded
    }

    static func save(_ store: SettingsStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(store)
        try data.write(to: fileURL, options: [.atomic])
    }
}
