import AppKit
import XCTest

final class VibeModeTests: XCTestCase {
    func testInvalidSleepFlagIsUnknown() {
        XCTAssertNil(PowerSnapshot.parseSleepDisabled("SleepDisabled 10"))
        XCTAssertNil(PowerSnapshot.parseSleepDisabled("SleepDisabled 1x"))
        XCTAssertNil(PowerSnapshot.parseSleepDisabled("sleep 1"))
    }

    func testLargeOutputIsComplete() {
        let result = ProcessRunner.run("/usr/bin/head", ["-c", "262144", "/dev/zero"], timeout: 2)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout.utf8.count, 262144)
    }
}

private final class FakePower {
    var flag: Bool? = false
    var marker = false
    var writes: [Bool] = []
    var reject = false
    var noEffect = false
    var unreadableAfterWrite = false

    func session() -> SleepSession {
        SleepSession(read: { self.flag }, marked: { self.marker }) { enabled in
            self.writes.append(enabled)
            if self.reject { throw PrivilegeError.cancelled }
            if self.noEffect { return }
            self.marker = enabled
            self.flag = self.unreadableAfterWrite ? nil : enabled
        }
    }
}

final class SleepTests: XCTestCase {
    func testReadDefaultAndExplicitSettings() {
        XCTAssertEqual(PowerSnapshot.parseSleepDisabled("SleepDisabled\t1"), true)
        XCTAssertEqual(PowerSnapshot.parseSleepDisabled("  SleepDisabled 0"), false)
        XCTAssertEqual(PowerSnapshot.parseSleepDisabled("Currently in use:\n sleep 1 (sleep prevented by test)"), false)
        XCTAssertNil(PowerSnapshot.parseSleepDisabled("Currently in use:"))
        XCTAssertNil(PowerSnapshot.parseSleepDisabled("SleepDisabled 1\nSleepDisabled 0"))
    }

    func testNormalAndQuitOnlyRestoreOnce() throws {
        let power = FakePower()
        var session = power.session()
        XCTAssertEqual(try session.begin(useHelper: true), .persistent)
        try session.restore()
        try session.restore()
        XCTAssertFalse(power.marker)
        XCTAssertEqual(power.flag, false)
        XCTAssertEqual(power.writes, [true, false])
    }

    func testExternalSleepSettingSurvivesNormalAndQuit() throws {
        let power = FakePower()
        power.flag = true
        var session = power.session()
        try session.restore()
        XCTAssertEqual(try session.begin(useHelper: true), .external)
        try session.restore()
        XCTAssertTrue(power.writes.isEmpty)
        XCTAssertEqual(power.flag, true)
    }

    func testNoPersistentChangesInTemporaryMode() throws {
        let power = FakePower()
        var session = power.session()
        XCTAssertEqual(try session.begin(useHelper: false), .temporary)
        try session.restore()
        XCTAssertTrue(power.writes.isEmpty)
    }

    func testUnknownInitialStateStopsActivation() {
        let power = FakePower()
        power.flag = nil
        var session = power.session()
        XCTAssertThrowsError(try session.begin(useHelper: true))
        XCTAssertTrue(power.writes.isEmpty)
    }

    func testDeniedActivationDoesNotSilentlyStart() throws {
        let power = FakePower()
        power.reject = true
        var session = power.session()
        XCTAssertThrowsError(try session.begin(useHelper: true))
        try session.restore()
        XCTAssertEqual(power.writes, [true])
    }

    func testFailedActivationReadbackCanRollBack() throws {
        let power = FakePower()
        var session = power.session()
        power.unreadableAfterWrite = true
        XCTAssertThrowsError(try session.begin(useHelper: true))
        power.unreadableAfterWrite = false
        try session.restore()
        XCTAssertEqual(power.writes, [true, false])
    }

    func testResetFailureKeepsRecoveryAcrossRelaunch() throws {
        let power = FakePower()
        var session = power.session()
        _ = try session.begin(useHelper: true)
        power.reject = true
        XCTAssertThrowsError(try session.restore())
        XCTAssertTrue(power.marker)
        var relaunched = power.session()
        XCTAssertThrowsError(try relaunched.begin(useHelper: true))
        XCTAssertThrowsError(try relaunched.restore())
        power.reject = false
        try relaunched.restore()
        XCTAssertFalse(power.marker)
        XCTAssertEqual(power.flag, false)
    }

    func testCommandSuccessDoesNotProveRestoration() throws {
        let power = FakePower()
        var session = power.session()
        _ = try session.begin(useHelper: true)
        power.noEffect = true
        XCTAssertThrowsError(try session.restore())
        XCTAssertTrue(session.expectsRestore)
        power.noEffect = false
        power.unreadableAfterWrite = true
        XCTAssertThrowsError(try session.restore())
        XCTAssertThrowsError(try session.begin(useHelper: true))
        power.flag = false
        try session.restore()
        XCTAssertFalse(session.expectsRestore)
    }

    func testLegacyDirtyFlagCannotAuthorizeAnExternalReset() throws {
        let power = FakePower()
        power.flag = true
        var session = power.session()
        XCTAssertThrowsError(try session.restore(legacyDirty: true))
        power.flag = nil
        XCTAssertThrowsError(try session.restore(legacyDirty: true))
        power.flag = false
        try session.restore(legacyDirty: true)
        XCTAssertTrue(power.writes.isEmpty)
    }
}

final class AppSafetyTests: XCTestCase {
    func testOnlyRegularAppsCanReceiveQuitRequests() {
        let url = URL(fileURLWithPath: "/Applications/Example.app")
        for policy in [NSApplication.ActivationPolicy.accessory, .prohibited] {
            XCTAssertFalse(AppQuitter.isUserFacing(policy: policy, bundleURL: url, bundleID: "test.example"))
        }
        XCTAssertTrue(AppQuitter.isUserFacing(policy: .regular, bundleURL: url, bundleID: "test.example"))
        XCTAssertFalse(AppQuitter.isUserFacing(policy: .regular, bundleURL: nil, bundleID: "test.example"))
        XCTAssertFalse(AppQuitter.isUserFacing(policy: .regular, bundleURL: url, bundleID: "com.apple.loginwindow"))
        let system = URL(fileURLWithPath: "/System/Library/CoreServices/Example.app")
        XCTAssertFalse(AppQuitter.isUserFacing(policy: .regular, bundleURL: system, bundleID: nil))
    }

    func testBatteryFloorIncludesBoundaryOnlyWhenUnplugged() {
        XCTAssertNotNil(VibeEntryRefusal.check(percent: 15, onAC: false, heat: .nominal, floor: 15))
        XCTAssertNotNil(VibeEntryRefusal.check(percent: 10, onAC: false, heat: .fair, floor: 15))
        XCTAssertNil(VibeEntryRefusal.check(percent: 16, onAC: false, heat: .nominal, floor: 15))
        XCTAssertNil(VibeEntryRefusal.check(percent: 5, onAC: true, heat: .nominal, floor: 15))
    }

    func testCriticalHeatBlocksEntryOnAC() {
        XCTAssertNotNil(VibeEntryRefusal.check(percent: 90, onAC: true, heat: .critical, floor: 15))
    }

    func testOptOutSurvivesReloadAfterLegacyMigration() throws {
        var settings = SettingsStore.default
        settings.allowlistVersion = nil
        settings.allowlist = []
        settings.migrateAllowlist()
        XCTAssertTrue(settings.allowlist.contains { $0.name == "Cursor" })
        settings.allowlist.removeAll { $0.name == "Cursor" }
        var copy = try JSONDecoder().decode(SettingsStore.self, from: JSONEncoder().encode(settings))
        copy.migrateAllowlist()
        XCTAssertFalse(copy.allowlist.contains { $0.name == "Cursor" })
    }

    func testKeepCodingToolsAndTheirHelpers() {
        let defaults = AllowlistItem.factoryDefaults
        for name in ["Cursor", "Claude", "ChatGPT Helper (Renderer)", "Codex", "Grok Bot", "Terminal"] {
            XCTAssertTrue(defaults.contains { $0.matches(bundleID: nil, localizedName: name, processName: nil) }, name)
        }
        XCTAssertFalse(defaults.contains { $0.matches(bundleID: "com.apple.Safari", localizedName: "Safari", processName: nil) })
    }

    func testNeverCloseNewAppsReusedPIDsOrNewListeners() {
        let original = RunningAppInfo(pid: 3, name: "Test", bundleID: "app1", bundleURL: nil, reasonKept: nil)
        let reused = RunningAppInfo(pid: 3, name: "Test", bundleID: "app2", bundleURL: nil, reasonKept: nil)
        let busy = RunningAppInfo(pid: 3, name: "Test", bundleID: "app1", bundleURL: nil, reasonKept: .listeningPort("8080"))
        XCTAssertEqual(AppQuitter.stillApproved([original], current: [original, reused, busy]), [original])
        XCTAssertTrue(AppQuitter.stillApproved([], current: [original]).isEmpty)
    }

    func testIncompletePortScanIsUntrusted() {
        let valid = "p42\ncnode\nn*:3000\nn127.0.0.1:3000\nn[::1]:8080\n"
        func scan(_ body: String, _ code: Int32 = 0, _ error: String = "") -> [ListeningProcess]? {
            ListeningPorts.checkedListeners(ProcessResult(exitCode: code, stdout: body, stderr: error))
        }
        XCTAssertEqual(scan(valid)?.map(\.port), ["3000", "8080"])
        XCTAssertNil(scan(valid, 1))
        XCTAssertNil(scan(valid, 0, "partial data"))
        XCTAssertNil(scan(valid + "pbad\n"))
        XCTAssertNil(scan(valid + "n*:999"))
        XCTAssertNil(scan(""))
    }

    func testMacOSFileDescriptorRecords() {
        let records = "p42\ncnode\nf12\nn*:3000\nf14\nn[::1]:8080\np63\ncApp\nf3\nn*:8443\n"
        XCTAssertEqual(ListeningPorts.parseLsofFields(records).map(\.port), ["3000", "8080", "8443"])
        XCTAssertTrue(ListeningPorts.parseLsofFields(records + "f9\n").isEmpty)
        XCTAssertTrue(ListeningPorts.parseLsofFields(records + "p700\ncother\n").isEmpty)
    }

    func testTimeoutDiscardsPartialResults() {
        let result = ProcessRunner.run("/bin/sleep", ["1"], timeout: 0.05)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.isEmpty)
    }

    func testNetworkWarnings() {
        let offline = NetworkSnapshot(wifiHardwareOn: true, wifiAssociated: false, ssid: nil, hasDefaultRoute: false)
        XCTAssertTrue(NetworkReadiness.from(offline).shouldWarnBeforeVibe)
        var online = offline
        online.wifiAssociated = true
        XCTAssertFalse(NetworkReadiness.from(online).shouldWarnBeforeVibe)
    }
}

final class RecoveryTests: XCTestCase {
    @MainActor
    func testQuitDuringTransitionWaitsThenRestoresOnlyOnce() throws {
        let power = FakePower()
        var session = power.session()
        XCTAssertEqual(try session.begin(useHelper: true), .persistent)
        let model = AppModel(settings: .default, keepAwake: KeepAwake(session: session),
                             save: { _ in XCTFail() }, notify: { _, _ in XCTFail() })
        model.isVibeMode = true
        model.isBusy = true
        XCTAssertFalse(model.prepareToQuit())
        XCTAssertTrue(model.isVibeMode)
        XCTAssertEqual(power.writes, [true])
        model.isBusy = false
        XCTAssertTrue(model.prepareToQuit())
        XCTAssertFalse(model.isVibeMode)
        XCTAssertTrue(model.prepareToQuit())
        XCTAssertEqual(power.writes, [true, false])
    }

    @MainActor
    func testQuitRetriesVerificationWithoutResettingTwice() throws {
        let power = FakePower()
        var session = power.session()
        _ = try session.begin(useHelper: true)
        let model = AppModel(settings: .default, keepAwake: KeepAwake(session: session),
                             save: { _ in XCTFail() }, notify: { _, _ in })
        model.isVibeMode = true
        power.unreadableAfterWrite = true
        XCTAssertFalse(model.prepareToQuit())
        XCTAssertTrue(model.recoveryPending)
        XCTAssertFalse(model.prepareToQuit())
        power.flag = false
        XCTAssertTrue(model.prepareToQuit())
        XCTAssertFalse(model.recoveryPending)
        XCTAssertEqual(power.writes, [true, false])
    }

    @MainActor
    func testFailedRecoveryNeverReportsNormalUntilRetry() {
        let power = FakePower()
        power.marker = true
        power.flag = true
        power.reject = true
        var notifications = [String]()
        let model = AppModel(settings: .default, keepAwake: KeepAwake(session: power.session()),
                             save: { _ in }, notify: { title, _ in notifications.append(title) })
        model.recoverInterruptedSession()
        XCTAssertTrue(model.recoveryPending)
        XCTAssertFalse(model.statusLine.contains("Normal"))
        XCTAssertFalse(model.prepareToQuit())
        XCTAssertFalse(notifications.contains("VibeMode is Normal"))
        power.reject = false
        model.selectNormal()
        XCTAssertFalse(model.recoveryPending)
        XCTAssertTrue(model.statusLine.contains("Normal"))
        XCTAssertTrue(model.prepareToQuit())
        XCTAssertEqual(notifications.filter { $0 == "VibeMode is Normal" }.count, 1)
        XCTAssertEqual(power.writes, [false, false, false])
    }

    @MainActor
    func testLegacySignalsSurviveFailureAndClearTogether() {
        var settings = SettingsStore.default
        settings.vibeSessionDirty = true
        settings.lastEnabledSleepDisabled = true
        let power = FakePower()
        power.flag = true
        var saved = [SettingsStore]()
        let model = AppModel(settings: settings, keepAwake: KeepAwake(session: power.session()),
                             save: { saved.append($0) }, notify: { _, _ in })
        model.recoverInterruptedSession()
        XCTAssertTrue(model.recoveryPending)
        XCTAssertTrue(saved.isEmpty)
        power.flag = false
        model.selectNormal()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.vibeSessionDirty, false)
        XCTAssertEqual(saved.first?.lastEnabledSleepDisabled, false)
        XCTAssertTrue(power.writes.isEmpty)
    }
}

final class MonitorTests: XCTestCase {
    @MainActor
    func testChangingThresholdTakesEffectImmediately() {
        let safety = SafetyMonitor(battery: { BatteryInfo(percent: 22, isOnAC: false) }, thermal: { .nominal })
        defer { safety.stop() }
        var events = [Int]()
        safety.start(thresholdPercent: 15, onBatteryBelow: { events.append($0) }, onCriticalHeat: {})
        XCTAssertTrue(events.isEmpty)
        safety.updateThreshold(22)
        safety.poll()
        XCTAssertEqual(events, [22])
    }

    @MainActor
    func testThermalEventOnlyFiresOncePerSession() {
        var heat = ProcessInfo.ThermalState.nominal
        let safety = SafetyMonitor(battery: { BatteryInfo(percent: 90, isOnAC: true) }, thermal: { heat })
        defer { safety.stop() }
        var events = 0
        safety.start(thresholdPercent: 15, onBatteryBelow: { _ in XCTFail() }, onCriticalHeat: { events += 1 })
        heat = .critical
        safety.poll()
        safety.poll()
        XCTAssertEqual(events, 1)
    }
}
