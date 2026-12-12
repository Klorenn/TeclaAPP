import AppKit
import SwiftUI
import TeclaKit

struct MenuView: View {
    let model: AppModel
    let loginItem: LoginItem

    @Environment(\.openWindow) private var openWindow

    private static let privacyURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    var body: some View {
        Text(StatusFormatter.detail(model.state, battery: model.currentBattery))
        if let line = StatusFormatter.batteryLine(model.currentBattery, estimate: model.batteryEstimate,
                                                  now: model.batteryClock) {
            Text(line)
        }
        if let message = model.currentMessage { Text(message) }
        if let lighting = model.savedLighting {
            Text("Luz: \(lighting.effectName) · Brillo \(lighting.brightness)")
        }
        if model.state == .noPermission {
            Divider()
            Button("Abrir Ajustes de privacidad") { NSWorkspace.shared.open(Self.privacyURL) }
        }
        Divider()
        Button("Abrir ajustes…") {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Toggle("Abrir al iniciar sesión", isOn: Binding(
            get: { loginItem.isEnabled }, set: { loginItem.set($0) }))
        Divider()
        Button("Salir") { NSApplication.shared.terminate(nil) }
    }
}
