#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import AppKit
import SwiftUI
import TeclaKit

struct MenuView: View {
    let model: AppModel
    let loginItem: LoginItem
    let prefs: AppPreferences

    @Environment(\.openWindow) private var openWindow

    private static let privacyURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    var body: some View {
        // Read for Observation: every text below follows the language.
        let _ = prefs.language
        Text(StatusFormatter.detail(model.state, battery: model.currentBattery,
                                    recognizedBattery: model.recognizedBattery))
            .onAppear {
                // The menu opened: the permission and the login item may have changed meanwhile.
                model.recheckPermission()
                loginItem.refresh()
            }
        if let line = StatusFormatter.batteryLine(model.currentBattery, estimate: model.batteryEstimate,
                                                  now: model.batteryClock) {
            Text(line)
        }
        if let message = model.currentMessage { Text(message) }
        if let lighting = model.savedLighting {
            Text(tr("Luz: %@ · Brillo %ld", LightingSummary.name(for: lighting.effect), lighting.brightness))
        }
        if model.state == .noPermission {
            Divider()
            Button(tr("Abrir Ajustes de privacidad")) { NSWorkspace.shared.open(Self.privacyURL) }
        }
        Divider()
        Button(tr("Abrir ajustes…")) {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Toggle(tr("Abrir al iniciar sesión"), isOn: Binding(
            get: { loginItem.isEnabled }, set: { loginItem.set($0) }))
        if loginItem.needsApproval {
            Text(tr("Falta permitirlo en Ajustes del Sistema › General › Ítems de inicio y extensiones"))
            Button(tr("Abrir Ítems de inicio y extensiones…")) { loginItem.openSystemSettings() }
        }
        Divider()
        Button(tr("Salir")) { NSApplication.shared.terminate(nil) }
    }
}
#endif
