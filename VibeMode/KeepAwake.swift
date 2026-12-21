import CoreWLAN
import Darwin
import Darwin.Mach
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Handles only VibeMode's own holds. Persistent writes go through SleepSession.
final class KeepAwake {
    private var assertionID: IOPMAssertionID = 0
    private var assertionHeld = false
    private var ioConnect: io_connect_t = 0
    private var ioService: io_object_t = 0
    private var temporaryOverride = false
    private var session: SleepSession
    private var maintainWiFi = false

    init(session: SleepSession = SleepSession()) {
        self.session = session
    }

    var hasInterruptedSession: Bool { session.marked() }

    func enterVibe(useHelper: Bool) throws -> SleepSession.Mode {
        let mode = try session.begin(useHelper: useHelper)
        if mode == .temporary {
            guard applyClamshellOverride(disableLidSleep: true) else {
                closeIOKit()
                throw SleepSession.Failure.activation
            }
            temporaryOverride = true
        }
        maintainWiFi = CWWiFiClient.shared().interface()?.powerOn() == true
        takeIdleAssertion()
        return mode
    }

    func restore(legacyDirty: Bool) throws {
        maintainWiFi = false
        releaseIdleAssertion()
        if temporaryOverride {
            guard applyClamshellOverride(disableLidSleep: false) else {
                throw SleepSession.Failure.restoration
            }
            temporaryOverride = false
            closeIOKit()
        }
        try session.restore(legacyDirty: legacyDirty)
        guard !assertionHeld else { throw SleepSession.Failure.restoration }
    }

    func reassert() -> Bool {
        if maintainWiFi, let wifi = CWWiFiClient.shared().interface(), !wifi.powerOn() {
            try? wifi.setPower(true)
        }
        if temporaryOverride {
            return applyClamshellOverride(disableLidSleep: true)
        }
        // Never undo a manual sleep reset.
        return PowerSnapshot.sleepDisabledFlag() == true
    }

    // MARK: - IOPM assertions (idle sleep, not lid)

    private func takeIdleAssertion() {
        if assertionHeld { return }
        var aid: IOPMAssertionID = 0
        let name = "VibeMode is keeping this Mac awake for coding agents" as CFString
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name,
            &aid
        )
        if kr == kIOReturnSuccess {
            assertionID = aid
            assertionHeld = true
        }
    }

    private func releaseIdleAssertion() {
        if assertionHeld, IOPMAssertionRelease(assertionID) == kIOReturnSuccess {
            assertionHeld = false
            assertionID = 0
        }
    }

    // MARK: - IOKit clamshell (selector 12)

    /// `kPMSetClamshellSleepState` in xnu `RootDomainUserClient`. Input 1 disables
    /// lid-close sleep; 0 restores it. No entitlement, no root.
    @discardableResult
    private func applyClamshellOverride(disableLidSleep: Bool) -> Bool {
        if !ensureIOKitConnection() { return false }
        let inputs: [UInt64] = [disableLidSleep ? 1 : 0]
        var outputCount: UInt32 = 0
        let kr = inputs.withUnsafeBufferPointer { buf -> kern_return_t in
            IOConnectCallScalarMethod(
                ioConnect,
                UInt32(12),
                buf.baseAddress,
                1,
                nil,
                &outputCount
            )
        }
        return kr == KERN_SUCCESS
    }

    private func ensureIOKitConnection() -> Bool {
        if ioConnect != 0 { return true }
        let matching = IOServiceMatching("IOPMrootDomain")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return false }
        ioService = service
        var connect: io_connect_t = 0
        // C exposes mach_task_self() as a macro; Swift only imports mach_task_self_.
        let kr = IOServiceOpen(service, mach_task_self_, 0, &connect)
        guard kr == KERN_SUCCESS else {
            IOObjectRelease(service)
            ioService = 0
            return false
        }
        ioConnect = connect
        return true
    }

    private func closeIOKit() {
        if ioConnect != 0 {
            IOServiceClose(ioConnect)
            ioConnect = 0
        }
        if ioService != 0 {
            IOObjectRelease(ioService)
            ioService = 0
        }
    }
}
