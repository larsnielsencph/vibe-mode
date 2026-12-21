import AppKit
import Combine
import Foundation
import SwiftUI

struct VibeEntryRefusal {
    var title: String
    var status: String
    var detail: String

    static func check(percent: Int?, onAC: Bool, heat: ProcessInfo.ThermalState, floor: Int) -> Self? {
        if heat == .critical {
            return Self(title: "Stayed in Normal", status: "critical heat",
                        detail: "No apps were closed. Let your Mac cool down before trying again.")
        }
        if !onAC, let percent, percent <= floor {
            return Self(title: "Stayed in Normal", status: "battery at or below \(floor)%",
                        detail: "Battery is at \(percent)%. No apps were closed. Connect power and try again.")
        }
        return nil
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel(settings: SettingsDisk.load(), keepAwake: KeepAwake(),
                                 save: SettingsDisk.save, notify: AppNotifications.send)

    @Published var settings: SettingsStore {
        didSet {
            do {
                try save(settings)
            } catch {
                lastError = "Could not save preferences. " + error.localizedDescription
            }
            if isVibeMode && settings.clampedBatteryThreshold != oldValue.clampedBatteryThreshold {
                safety.updateThreshold(settings.clampedBatteryThreshold)
            }
        }
    }
    @Published var isVibeMode = false
    @Published private(set) var recoveryPending = false
    @Published var isBusy = false
    @Published var statusLine = "Normal · stock macOS sleep"
    @Published var keepAliveDetail = ""
    @Published var lastError: String?
    @Published var listeners: [ListeningProcess] = []
    @Published var keptApps: [RunningAppInfo] = []
    @Published var launchAtLogin = false

    let safety = SafetyMonitor()
    private let keepAwake: KeepAwake
    private let save: (SettingsStore) throws -> Void
    private let notify: (String, String) -> Void
    private var refreshTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    private var reassertTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    init(settings: SettingsStore, keepAwake: KeepAwake,
         save: @escaping (SettingsStore) throws -> Void, notify: @escaping (String, String) -> Void) {
        self.settings = settings
        self.keepAwake = keepAwake
        self.save = save
        self.notify = notify
        safety.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    var batteryText: String {
        if let pct = safety.batteryPercent {
            return "\(pct)%"
        }
        return "—"
    }

    var thermalText: String {
        switch safety.thermalState {
        case .nominal: return "cool"
        case .fair: return "warm"
        case .serious: return "hot"
        case .critical: return "critical heat"
        @unknown default: return "unknown"
        }
    }

    // MARK: - Lifecycle

    func handleLaunchSafety() {
        AppNotifications.requestPermission()
        recoverInterruptedSession()
        refreshStatus()
    }

    func recoverInterruptedSession() {
        if keepAwake.hasInterruptedSession || settings.vibeSessionDirty || settings.lastEnabledSleepDisabled {
            restore(reason: "Recovered after an interrupted session.")
        }
    }

    func prepareToQuit() -> Bool {
        guard !isBusy else { return false }
        if !isVibeMode && !recoveryPending { return true }
        return restore(reason: nil)
    }

    @discardableResult
    private func restore(reason: String?) -> Bool {
        stopVibeTimers()
        isVibeMode = false
        keepAliveDetail = ""
        let legacy = settings.vibeSessionDirty || settings.lastEnabledSleepDisabled
        do {
            try keepAwake.restore(legacyDirty: legacy)
        } catch {
            recoveryPending = true
            statusLine = "Sleep restoration unconfirmed"
            lastError = legacy
                ? "Version 1.0 did not record ownership. Check SleepDisabled in Power before retrying."
                : error.localizedDescription
            notify(statusLine, lastError ?? "Retry in VibeMode.")
            return false
        }
        recoveryPending = false
        lastError = nil
        if legacy {
            var next = settings
            next.vibeSessionDirty = false
            next.lastEnabledSleepDisabled = false
            settings = next
        }
        statusLine = "Normal · session ended"
        if let reason { notify("VibeMode is Normal", reason) }
        return true
    }

    // MARK: - Mode switch

    func selectNormal() {
        guard !isBusy else { return }
        if recoveryPending {
            restore(reason: "Sleep settings verified.")
            return
        }
        guard isVibeMode else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            let allowed = await Biometrics.confirmSwitch(
                enabled: settings.isTouchIDEnabled && Privilege.installed,
                reason: "Switch VibeMode to Normal"
            )
            guard isVibeMode else { return } // Safety may have intervened during authentication.
            if allowed {
                restore(reason: "You switched back to Normal.")
            } else {
                lastError = "Authentication cancelled."
            }
        }
    }

    func selectVibe() {
        guard !isBusy, !isVibeMode, !recoveryPending else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            await enableVibe()
        }
    }

    private func enableVibe() async {
        lastError = nil
        if let refusal = refusalToEnterVibe() {
            presentRefusal(refusal)
            return
        }
        let network = NetworkReadiness.current()
        if network.shouldWarnBeforeVibe && !ConfirmNetwork.run(network) { return }

        let first = await ListeningPorts.current()
        let proposed = first.map { AppQuitter.appsToQuit(allowlist: settings.allowlist, listeners: $0) } ?? []
        var remember = false
        if settings.askBeforeQuitting, first != nil {
            let choice = ConfirmQuit.run(appNames: proposed.map(\.name))
            guard choice.proceed else { return }
            remember = choice.dontAskAgain
        }

        do {
            let useHelper: Bool
            if Privilege.installed {
                guard await Biometrics.confirmSwitch(
                    enabled: settings.isTouchIDEnabled, reason: "Switch VibeMode to Vibe"
                ) else {
                    lastError = "Authentication cancelled."
                    return
                }
                useHelper = true
            } else {
                guard let choice = try await choosePowerMode() else { return }
                useHelper = choice
            }

            // Refresh after all prompts. No further suspension before starting the monitor.
            let latest = await ListeningPorts.current()
            if let refusal = refusalToEnterVibe() {
                presentRefusal(refusal)
                return
            }
            let mode = try keepAwake.enterVibe(useHelper: useHelper)
            keepAliveDetail = mode.rawValue
            isVibeMode = true
            beginVibeTimers()
            if let refusal = refusalToEnterVibe() {
                if restore(reason: nil) { presentRefusal(refusal) }
                return
            }
            if first != nil, let latest {
                let current = AppQuitter.appsToQuit(allowlist: settings.allowlist, listeners: latest)
                let targets = AppQuitter.stillApproved(proposed, current: current)
                _ = AppQuitter.quitGracefully(targets)
                if remember { settings.askBeforeQuitting = false }
            } else {
                lastError = "Could not verify local ports. All apps were left open."
            }
            refreshStatus()
            if settings.warnAboutHeat {
                AppNotifications.send(title: "Vibe mode is on", body:
                    "Keep your Mac well ventilated. Battery limit: \(settings.clampedBatteryThreshold)%.")
            }
        } catch {
            if restore(reason: nil) { lastError = error.localizedDescription }
        }
    }

    private func choosePowerMode() async throws -> Bool? {
        let prompt = NSAlert()
        prompt.messageText = "Choose how to keep your Mac awake"
        prompt.informativeText = """
        Install or replace the helper to let this account switch sleep without a password. Any process in this account can request the two changes. A startup job restores interrupted sessions. Touch ID protects switches inside VibeMode only.

        Temporary mode uses a less reliable lid override without changing administrator permissions.
        """
        prompt.addButton(withTitle: "Install helper…")
        prompt.addButton(withTitle: "Temporary only")
        prompt.addButton(withTitle: "Cancel")
        switch prompt.runModal() {
        case .alertFirstButtonReturn:
            try await Task.detached { try Privilege.installPasswordlessHelper() }.value
            settings.sudoersInstalled = Privilege.installed
            return true
        case .alertSecondButtonReturn: return false
        default: return nil
        }
    }

    private func refusalToEnterVibe() -> VibeEntryRefusal? {
        safety.poll()
        return VibeEntryRefusal.check(
            percent: safety.batteryPercent, onAC: safety.isOnAC, heat: safety.thermalState,
            floor: settings.clampedBatteryThreshold
        )
    }

    private func presentRefusal(_ refusal: VibeEntryRefusal) {
        statusLine = "Normal · \(refusal.status)"
        lastError = refusal.detail
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = refusal.title
        alert.informativeText = refusal.detail
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Settings")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    // MARK: - Settings actions

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            launchAtLogin = LoginItem.isEnabled()
        } catch {
            lastError = error.localizedDescription
            launchAtLogin = LoginItem.isEnabled()
        }
    }

    func configureHelper(install: Bool) {
        guard !isBusy, !isVibeMode, !recoveryPending else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            lastError = nil
            do {
                try await Task.detached {
                    if install {
                        try Privilege.installPasswordlessHelper()
                    } else {
                        try Privilege.removePasswordlessHelper()
                    }
                }.value
            } catch {
                lastError = error.localizedDescription
            }
            settings.sudoersInstalled = Privilege.installed
        }
    }

    func resetAllowlist() {
        settings.allowlist = AllowlistItem.factoryDefaults
    }

    func addAppToAllowlist() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose an app that should stay open in Vibe mode."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bundle = Bundle(url: url)
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let bid = bundle?.bundleIdentifier ?? ""
        let process = url.deletingPathExtension().lastPathComponent
        var item = AllowlistItem(name: name, bundleIDs: bid.isEmpty ? [] : [bid], processNames: [process])
        if settings.allowlist.contains(where: { $0.bundleIDs.contains(bid) && !bid.isEmpty }) {
            return
        }
        item.id = UUID()
        settings.allowlist.append(item)
    }

    func removeAllowlist(_ item: AllowlistItem) {
        settings.allowlist.removeAll { $0.id == item.id }
    }

    func refreshStatus() {
        safety.poll()
        if settings.sudoersInstalled != Privilege.installed {
            settings.sudoersInstalled = Privilege.installed
        }
        launchAtLogin = LoginItem.isEnabled()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let scan = await ListeningPorts.current()
            guard let self, !Task.isCancelled else { return }
            listeners = scan ?? []
            keptApps = AppQuitter.appsKept(allowlist: settings.allowlist, listeners: listeners)
            updateStatusLine()
        }
        updateStatusLine()
    }

    private func updateStatusLine() {
        guard !recoveryPending else { return }
        let kept = keptSummary()
        let network = NetworkReadiness.current().menuLabel
        if isVibeMode {
            statusLine = "Battery \(batteryText) · \(network) · keeping \(kept)"
        } else {
            statusLine = "Battery \(batteryText) · Normal · \(network)"
        }
    }

    func keptSummary() -> String {
        var labels: [String] = keptApps.map(\.name)
        let keptPIDs = Set(keptApps.map(\.pid))
        for listener in listeners where !keptPIDs.contains(listener.pid) {
            labels.append(listener.shortLabel)
        }
        let unique = labels.reduce(into: [String]()) { acc, next in
            if !acc.contains(where: { $0.caseInsensitiveCompare(next) == .orderedSame }) {
                acc.append(next)
            }
        }
        if unique.isEmpty { return "allowlisted tools & local ports" }
        if unique.count <= 4 { return unique.joined(separator: ", ") }
        return unique.prefix(3).joined(separator: ", ") + " +\(unique.count - 3)"
    }

    // MARK: - Timers

    private func beginVibeTimers() {
        stopVibeTimers()
        safety.start(
            thresholdPercent: settings.clampedBatteryThreshold,
            onBatteryBelow: { [weak self] percent in
                Task { @MainActor in
                    guard let self, self.isVibeMode else { return }
                    self.restore(reason: "Battery dropped to \(percent)%.")
                }
            },
            onCriticalHeat: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isVibeMode else { return }
                    self.restore(reason: "macOS reported critical thermal pressure.")
                }
            }
        )
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus() }
        }
        reassertTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVibeMode, !self.keepAwake.reassert() else { return }
                self.restore(reason: "VibeMode lost its keep-awake hold.")
            }
        }
        if settings.warnAboutHeat, safety.thermalState == .serious || safety.thermalState == .critical {
            AppNotifications.send(
                title: "VibeMode heat warning",
                body: "This Mac is already warm. Ensure good ventilation."
            )
        }
    }

    private func stopVibeTimers() {
        safety.stop()
        refreshTimer?.invalidate()
        refreshTimer = nil
        reassertTimer?.invalidate()
        reassertTimer = nil
    }

}
