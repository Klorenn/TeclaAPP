#if os(macOS)  // SMAppService: the Mac's login item.
import ServiceManagement
import Testing
@testable import TeclaApp

/// M9: «Abrir al iniciar sesión» is on only when enabled; waiting for approval in System
/// Settings shows the hint and the button.
@MainActor
@Test func loginItemStates() {
    #expect(LoginItem.isOn(for: .enabled) && !LoginItem.awaitsApproval(for: .enabled))
    #expect(!LoginItem.isOn(for: .requiresApproval) && LoginItem.awaitsApproval(for: .requiresApproval))
    #expect(!LoginItem.isOn(for: .notRegistered) && !LoginItem.awaitsApproval(for: .notRegistered))
    #expect(!LoginItem.isOn(for: .notFound) && !LoginItem.awaitsApproval(for: .notFound))
}
#endif
