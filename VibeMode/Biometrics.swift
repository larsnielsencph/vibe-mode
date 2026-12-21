import AppKit
import LocalAuthentication

enum Biometrics {
    static var isAvailable: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        case .faceID: return "Face ID"
        default: return "biometrics"
        }
    }

    /// Confirms the user with the Mac's enrolled fingerprint (or other biometrics).
    /// If biometrics are unavailable, require explicit local device authentication.
    @MainActor
    static func confirmSwitch(enabled: Bool, reason: String) async -> Bool {
        guard enabled else { return true }
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = ""
        NSApp.activate(ignoringOtherApps: true)
        do {
            return try await context.evaluatePolicy(
                isAvailable ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication,
                localizedReason: reason
            )
        } catch {
            return false
        }
    }
}
