import SwiftUI
import TeclaKit

extension Notification.Name {
    static let teclaOpenSettings = Notification.Name("local.tecla.openSettings")
}

/// Opening Tecla again (Finder, Spotlight, `open`) shows the settings window: on a Mac with a
/// notch the menu-bar icon can be hidden, and this is the way in that never depends on it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .teclaOpenSettings, object: nil)
        return true
    }
}

/// The menu-bar label. It is the one view alive for the whole run, so it also opens the
/// settings window on reopen and keeps `estado.txt` current.
private struct MenuLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let title = StatusFormatter.menuTitle(model.currentBattery)
        let charging = model.currentBattery?.isCharging == true
        let status = StatusFile.text(for: model)
        HStack(spacing: 4) {
            Image(systemName: "keyboard")
            // The bolt goes inside the Text: the menu bar keeps one image and one text.
            Text(charging ? "\(title) \(Image(systemName: "bolt.fill"))" : "\(title)")
        }
        .id(title + (charging ? " ⚡" : ""))
        .onAppear { StatusFile.write(status) }
        .onChange(of: status) { _, new in StatusFile.write(new) }
        .onReceive(NotificationCenter.default.publisher(for: .teclaOpenSettings)) { _ in
            openWindow(id: "settings")
            NSApp.activate()
        }
    }
}

@main
struct TeclaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var loginItem = LoginItem()
    @State private var keyLabels = KeyLabels()

    init() {
        Self.leaveIfAlreadyRunning()
        let model = AppModel()
        _model = State(initialValue: model)
        model.start()
    }

    /// Only one Tecla at a time (`SingleInstance`): a copy launched earlier and still running
    /// is brought forward and this one quits before opening anything.
    private static func leaveIfAlreadyRunning() {
        let bundleID = Bundle.main.bundleIdentifier
        let running = (bundleID.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? [])
            .filter { !$0.isTerminated }
        let own = NSRunningApplication.current
        guard let pid = SingleInstance.copyToDeferTo(
            bundleID: bundleID, own: SingleInstance.Copy(pid: own.processIdentifier, launched: own.launchDate),
            running: running.map { SingleInstance.Copy(pid: $0.processIdentifier, launched: $0.launchDate) })
        else { return }
        running.first { $0.processIdentifier == pid }?.activate()
        exit(0)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model, loginItem: loginItem)
        } label: {
            MenuLabel(model: model)
        }

        Window("Tecla", id: "settings") {
            SettingsWindow(model: model, keyLabels: keyLabels)
        }
        .defaultSize(width: 1040, height: 780)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
