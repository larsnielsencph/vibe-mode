import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draftThreshold: Double = 15

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            allowlistTab
                .tabItem { Label("Allowlist", systemImage: "checkmark.shield") }
            powerTab
                .tabItem { Label("Power", systemImage: "bolt.horizontal") }
        }
        .frame(width: 560, height: 520)
        .onAppear {
            draftThreshold = Double(model.settings.clampedBatteryThreshold)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private var generalTab: some View {
        Form {
            Section {
                Toggle("Launch VibeMode at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.toggleLaunchAtLogin($0) }
                ))
                Text("Check for interrupted sessions when you log in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Use \(Biometrics.methodName) to switch modes", isOn: Binding(
                    get: { model.settings.isTouchIDEnabled },
                    set: { model.settings.useTouchID = $0 }
                ))
                Text("With the helper installed, authenticate manual switches in VibeMode. If Touch ID is unavailable, use your Mac login. Automatic stops skip authentication.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Safety") {
                HStack {
                    Text("Revert at or below")
                    Spacer()
                    Text("\(Int(draftThreshold))%")
                        .monospacedDigit()
                }
                Slider(value: $draftThreshold, in: 5...40, step: 1) { editing in
                    if !editing {
                        model.settings.batteryThresholdPercent = Int(draftThreshold)
                    }
                }
                Toggle("Warn about heat when entering Vibe", isOn: boolBinding(\.warnAboutHeat))
                Text("Critical thermal pressure always ends Vibe.")
                Toggle("Ask before quitting apps", isOn: boolBinding(\.askBeforeQuitting))
            }

            Section("Now") {
                LabeledContent("Battery", value: model.batteryText)
                LabeledContent("Network", value: NetworkReadiness.current().menuLabel)
                LabeledContent("Power", value: model.safety.isOnAC ? "Power adapter" : "Battery")
                LabeledContent("Heat", value: model.thermalText)
                LabeledContent("Mode", value: model.recoveryPending ? "Check sleep" : model.isVibeMode ? "Vibe" : "Normal")
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var allowlistTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apps on this list stay open in Vibe mode, together with anything already listening on a local TCP port (dev servers). Everything else that looks like a normal app is asked to Quit.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach(model.settings.allowlist) { item in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.headline)
                            if !item.bundleIDs.isEmpty {
                                Text(item.bundleIDs.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            if !item.processNames.isEmpty {
                                Text("Process: \(item.processNames.joined(separator: ", "))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            model.removeAllowlist(item)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            HStack {
                Button("Add app…") { model.addAppToAllowlist() }
                Button("Restore defaults") { model.resetAllowlist() }
                Spacer()
            }
        }
        .padding(20)
    }

    private var powerTab: some View {
        Form {
            Section("Closed-lid keep-awake") {
                Text("Temporary mode relies on an undocumented lid override. The optional helper verifies the system sleep setting and records when VibeMode changed it.")
                LabeledContent("SleepDisabled now", value: flagText)
                LabeledContent("Helper files", value: model.settings.sudoersInstalled ? "Present" :
                    Privilege.sudoersPresent() ? "Legacy or incomplete" : "Not installed")
                LabeledContent("Boot job file", value: Privilege.safetynetPresent() ? "Present" : "Not installed")
                Button("Install or replace helper…") {
                    model.configureHelper(install: true)
                }
                .disabled(model.isBusy || model.isVibeMode || model.recoveryPending)
                Text("Grants this account password-free access to the two power actions, including from other processes. Replaces previous rules and installs a recovery job for the next boot.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Remove helper", role: .destructive) {
                    model.configureHelper(install: false)
                }
                .disabled(model.isBusy || model.isVibeMode || model.recoveryPending || (!Privilege.sudoersPresent() && !Privilege.safetynetPresent()))
            }

            if let error = model.lastError {
                Text(error).foregroundStyle(.orange)
            }

            Section("If something goes wrong") {
                Text("Manual reset only if you want to enable sleep system-wide. Then retry in VibeMode.")
                    .font(.callout)
                Text("sudo pmset -a disablesleep 0")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var flagText: String {
        switch PowerSnapshot.sleepDisabledFlag() {
        case true: return "1 (sleep disabled)"
        case false: return "0 (sleep allowed)"
        case nil: return "unknown"
        }
    }

    private func boolBinding(_ keyPath: WritableKeyPath<SettingsStore, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { model.settings[keyPath: keyPath] = $0 }
        )
    }
}
