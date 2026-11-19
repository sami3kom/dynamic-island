import Foundation
import ServiceManagement

/// Launch at login through the modern Login Items API (System Settings →
/// General → Login Items). Only works when running as a real .app bundle.
@MainActor
enum LaunchAtLogin {
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static var isEnabled: Bool {
        isAvailable && SMAppService.mainApp.status == .enabled
    }

    /// Returns the resulting state (registration can fail or need approval).
    @discardableResult
    static func set(_ on: Bool) -> Bool {
        guard isAvailable else { return false }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("[LaunchAtLogin] \(on ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        return isEnabled
    }
}
