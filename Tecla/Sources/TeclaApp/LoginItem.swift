import Observation
import ServiceManagement

/// «Abrir al iniciar sesión», backed by `SMAppService.mainApp`.
@MainActor @Observable
final class LoginItem {
    private(set) var isEnabled: Bool

    init() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Keep the real state: the toggle snaps back if the system refused.
        }
        isEnabled = SMAppService.mainApp.status == .enabled
    }
}
