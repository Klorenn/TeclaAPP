#if os(macOS)  // SMAppService; the Mac's menu and «General» only.
import Observation
import ServiceManagement

/// «Abrir al iniciar sesión», backed by `SMAppService.mainApp`.
@MainActor @Observable
final class LoginItem {
    private(set) var isEnabled: Bool
    /// Registered, but the user still has to allow it in System Settings › Login Items.
    private(set) var needsApproval: Bool

    init() {
        let status = SMAppService.mainApp.status
        isEnabled = Self.isOn(for: status)
        needsApproval = Self.awaitsApproval(for: status)
    }

    static func isOn(for status: SMAppService.Status) -> Bool { status == .enabled }
    static func awaitsApproval(for status: SMAppService.Status) -> Bool { status == .requiresApproval }

    func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Keep the real state: the toggle snaps back if the system refused.
        }
        refresh()
    }

    /// Reads the state again: the user may have allowed it in System Settings meanwhile.
    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = Self.isOn(for: status)
        needsApproval = Self.awaitsApproval(for: status)
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif
