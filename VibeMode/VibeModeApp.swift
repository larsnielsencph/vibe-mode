import AppKit
import SwiftUI

@main
struct VibeModeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            MenuBarLabel(isVibe: model.isVibeMode, isBusy: model.isBusy, recoveryPending: model.recoveryPending)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

/// The warning state takes priority over both mode icons.
struct MenuBarLabel: View {
    let isVibe: Bool
    let isBusy: Bool
    let recoveryPending: Bool

    var body: some View {
        Image(systemName: iconName)
            .symbolRenderingMode(.hierarchical)
            .accessibilityLabel(recoveryPending ? "Sleep restoration unconfirmed" : isVibe ? "VibeMode: Vibe" : "VibeMode: Normal")
    }

    private var iconName: String {
        if recoveryPending { return "exclamationmark.triangle.fill" }
        if isBusy { return "ellipsis.circle" }
        return isVibe ? "bolt.horizontal.fill" : "moon.zzz"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // A second copy must never interpret a running instance as a crashed session.
        if let identifier = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            NSApp.terminate(nil)
            return
        }
        AppModel.shared.handleLaunchSafety()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppModel.shared.prepareToQuit() { return .terminateNow }
        guard AppModel.shared.recoveryPending else { return .terminateCancel }
        let warning = NSAlert()
        warning.messageText = "Sleep restoration unconfirmed"
        warning.informativeText = "Your Mac may stay awake. Check Power or retry before quitting."
        warning.addButton(withTitle: "Keep VibeMode open")
        warning.addButton(withTitle: "Quit anyway")
        return warning.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
